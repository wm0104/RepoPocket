import Foundation
import Combine

@MainActor final class CollaborationPhotoDraft: ObservableObject {
    @Published var text = ""
    @Published private(set) var photos: [CommentPhotoAttachment] = []
    @Published private(set) var busy = false
    @Published private(set) var progress = ""
    @Published private(set) var error = ""
    @Published private(set) var canChoosePhotos = false
    @Published private(set) var accessReason = "正在检查照片附件权限…"
    private var task: Task<Void, Never>?
    private var generation = UUID()

    func checkAccess(api: GitHub, repo: String) async {
        let token = generation
        do {
            _ = try await api.commentPhotoUploadAccess(repo)
            try validate(token, api: api)
            canChoosePhotos = true; accessReason = "每张照片最多 10 MiB；确认发送后才上传到 GitHub 原生附件。"
        } catch {
            guard generation == token, api.isCurrentSession, !Task.isCancelled else { return }
            canChoosePhotos = false; accessReason = error.localizedDescription
        }
    }
    func prepare(_ selection: PhotoLibrarySelection, api: GitHub) {
        guard !busy, api.isCurrentSession else { return }
        busy = true; error = ""; progress = "正在准备照片…"
        let token = generation
        task = Task {
            defer { if generation == token { busy = false; task = nil } }
            do {
                let worker = Task.detached(priority: .userInitiated) { try CommentPhotoPreparation.prepare(selection) }
                let files = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                try validate(token, api: api)
                photos.append(contentsOf: files)
            } catch {
                if generation == token, api.isCurrentSession, !RefreshFailure.isCancellation(error) { self.error = error.localizedDescription }
            }
        }
    }
    func remove(_ id: UUID) {
        guard !busy else { return }
        photos.removeAll { $0.id == id }
    }
    func selectionFailed(_ error: Error) {
        guard !busy else { return }
        self.error = error.localizedDescription
    }
    func submission(repo: String, number: Int?, title: String, replyContext: CommentReplyContext?, reservingPhotos: Bool) throws -> String {
        let body = reservingPhotos ? CommentPhotoRules.reservedText(text, photos: photos) : text
        guard CollaborationDraftRules.hasContent(number: number, title: title, text: body) else {
            throw AppError(text: number == nil ? "请填写议题标题。" : "请填写正文或选择照片。")
        }
        let submittedText = try number.flatMap { number in try replyContext?.submission(body, repo: repo, number: number) } ?? body
        _ = try CommunityMutationRules.request(number.map { .comment($0) } ?? .createIssue, title: title, text: submittedText)
        return submittedText
    }
    func send(api: GitHub, repo: String, number: Int?, title: String, replyContext: CommentReplyContext?,
              send: @escaping (String) async throws -> Void, completed: @escaping () -> Void) {
        guard !busy, api.isCurrentSession else { return }
        do { _ = try submission(repo: repo, number: number, title: title, replyContext: replyContext, reservingPhotos: true) }
        catch { self.error = error.localizedDescription; return }
        busy = true; error = ""; progress = "提交中…"
        let token = generation
        task = Task {
            var sendingComment = false
            defer { if generation == token { busy = false; task = nil } }
            do {
                while let photo = photos.first {
                    try validate(token, api: api)
                    progress = "正在上传照片（剩余 \(photos.count) 张）…"
                    let url = try await api.uploadCommentPhoto(repo, photo: photo)
                    try validate(token, api: api)
                    let safeURL = try CommentPhotoRules.validatedAssetURL(url)
                    text = CommentPhotoRules.appending(CommentPhotoRules.markdown(alt: photo.alt, url: safeURL), to: text)
                    photos.removeFirst()
                }
                try validate(token, api: api)
                let submittedText = try submission(repo: repo, number: number, title: title, replyContext: replyContext, reservingPhotos: false)
                progress = "正在发送正文…"; sendingComment = true
                try await send(submittedText)
                try validate(token, api: api)
                completed()
            } catch {
                guard generation == token, api.isCurrentSession, !RefreshFailure.isCancellation(error) else { return }
                self.error = error.localizedDescription + (sendingComment
                    ? "\n草稿和已上传照片链接已保留。未收到成功确认时，请先刷新讨论核实，再决定是否重试。"
                    : "\n未发送评论。草稿、已上传照片链接及剩余照片已保留，可检查后重试。")
            }
        }
    }
    func cancel() {
        generation = UUID(); task?.cancel(); task = nil; busy = false
    }
    private func validate(_ token: UUID, api: GitHub) throws {
        try Task.checkCancellation()
        guard token == generation, api.isCurrentSession else { throw CancellationError() }
    }
}
