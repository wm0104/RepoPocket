import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// nil is a normal cancellation. Successful batches retain original image bytes, in selection order.
struct PhotoLibraryPicker: View {
    let isValid: () -> Bool
    let completion: (Result<PhotoLibrarySelection?, Error>) -> Void
    @StateObject private var state = PhotoLibraryPickerState()
    var body: some View {
        ZStack {
            PhotoLibraryPickerController { results in state.load(results, isValid: isValid, completion: completion) }
            if state.busy {
                Color(uiColor: .systemBackground).ignoresSafeArea()
                VStack(spacing: 20) {
                    ProgressView("正在导入照片…")
                    Button("取消导入") { state.cancel(); completion(.success(nil)) }
                        .accessibilityIdentifier("photo-library-cancel-import")
                }
            }
        }
        .onDisappear { state.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: .githubAccountChanged)) { _ in
            state.cancel(); completion(.success(nil))
        }
    }
}

private struct PhotoLibraryPickerController: UIViewControllerRepresentable {
    let completion: ([PHPickerResult]) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }
    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1000
        configuration.selection = .ordered
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let completion: ([PHPickerResult]) -> Void
        init(completion: @escaping ([PHPickerResult]) -> Void) { self.completion = completion }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) { completion(results) }
    }
}

@MainActor private final class PhotoLibraryPickerState: ObservableObject {
    @Published private(set) var busy = false
    private var task: Task<Void, Never>?
    func load(_ results: [PHPickerResult], isValid: @escaping () -> Bool,
              completion: @escaping (Result<PhotoLibrarySelection?, Error>) -> Void) {
        guard task == nil else { return }
        guard isValid(), !results.isEmpty else { completion(.success(nil)); return }
        busy = true
        task = Task {
            defer { busy = false; task = nil }
            do {
                let selection = try PhotoLibrarySelection()
                for result in results {
                    try Task.checkCancellation()
                    guard isValid() else { throw CancellationError() }
                    try await Self.copy(result.itemProvider, into: selection)
                }
                try Task.checkCancellation()
                guard isValid() else { throw CancellationError() }
                completion(.success(selection))
            } catch {
                if !Task.isCancelled, isValid() { completion(.failure(error)) }
            }
        }
    }
    func cancel() { task?.cancel() }
    private static func copy(_ provider: NSItemProvider, into selection: PhotoLibrarySelection) async throws {
        let imageTypes = provider.registeredTypeIdentifiers.compactMap(UTType.init).filter { $0.conforms(to: .image) }
        guard let imageType = imageTypes.first(where: { $0.preferredFilenameExtension != nil }) ?? imageTypes.first else {
            throw PhotoLibraryError.unavailable
        }
        let type = imageType.identifier
        let request = PhotoLibraryFileRequest()
        let suggestedName = provider.suggestedName
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                guard request.begin(continuation) else { return }
                let progress = provider.loadFileRepresentation(forTypeIdentifier: type) { source, error in
                    // NSItemProvider calls on its internal queue. Copy before returning its borrowed URL.
                    let result = Result<Void, Error> {
                        try request.check()
                        if let error { throw error }
                        guard let source else { throw PhotoLibraryError.unavailable }
                        let ext = [(suggestedName as NSString?)?.pathExtension ?? "", source.pathExtension].first { value in
                            guard let candidate = UTType(filenameExtension: value) else { return false }
                            return candidate.conforms(to: imageType)
                        } ?? imageType.preferredFilenameExtension
                        guard let ext else { throw PhotoLibraryError.unavailable }
                        try selection.copy(source, suggestedName: suggestedName, preferredExtension: ext, check: request.check)
                    }
                    request.finish(result)
                }
                request.setProgress(progress)
            }
        }, onCancel: { request.cancel() })
    }
}

/// Cancellation resumes the waiter immediately; a late provider callback cannot publish a file.
private final class PhotoLibraryFileRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var completed = false
    private var progress: Progress?
    private var continuation: CheckedContinuation<Void, Error>?
    func begin(_ value: CheckedContinuation<Void, Error>) -> Bool {
        lock.lock()
        if cancelled { lock.unlock(); value.resume(throwing: CancellationError()); return false }
        continuation = value; lock.unlock(); return true
    }
    func setProgress(_ value: Progress) {
        lock.lock(); if !completed { progress = value }; let stopped = cancelled; lock.unlock()
        if stopped { value.cancel() }
    }
    func check() throws {
        lock.lock(); let stopped = cancelled; lock.unlock()
        if stopped { throw CancellationError() }
    }
    func finish(_ result: Result<Void, Error>) {
        lock.lock(); completed = true; let waiter = continuation; continuation = nil; progress = nil; lock.unlock()
        waiter?.resume(with: result)
    }
    func cancel() {
        lock.lock(); cancelled = true; completed = true; let waiter = continuation, loading = progress
        continuation = nil; progress = nil; lock.unlock()
        loading?.cancel(); waiter?.resume(throwing: CancellationError())
    }
}
