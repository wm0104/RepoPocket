import Foundation

/// Own this batch until its files have been consumed. Releasing it removes only its private copies.
/// The picker fills it serially before publishing; consumers then only read or transfer its files.
final class PhotoLibrarySelection: @unchecked Sendable {
    private let directory: URL
    private(set) var files: [URL] = []
    private var bytes: Int64 = 0

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("RepoPocket-photos-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: directory) }

    // Called synchronously inside loadFileRepresentation's background callback, while source is valid.
    func copy(_ source: URL, suggestedName: String?, preferredExtension: String?, check: () throws -> Void) throws {
        try check()
        let manager = FileManager.default
        let attrs = try manager.attributesOfItem(atPath: source.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? Int64.max
        guard attrs[.type] as? FileAttributeType == .typeRegular, size > 0 else { throw PhotoLibraryError.invalidFile }
        guard files.count < 1000, size <= 128 * 1024 * 1024,
              bytes <= 512 * 1024 * 1024 - size else { throw PhotoLibraryError.tooLarge }
        let name = Self.filename(source: source, suggestedName: suggestedName, preferredExtension: preferredExtension)
        let ext = (name as NSString).pathExtension
        let stem = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        var output = directory.appendingPathComponent(name), suffix = 2
        let names = Set(files.map { $0.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased() })
        while names.contains(output.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()) {
            output = directory.appendingPathComponent(stem + "-\(suffix)" + (ext.isEmpty ? "" : "." + ext))
            suffix += 1
        }
        var accepted = false
        defer { if !accepted { try? manager.removeItem(at: output) } }
        try Data().write(to: output, options: .withoutOverwriting)
        let reader = try FileHandle(forReadingFrom: source)
        defer { try? reader.close() }
        let writer = try FileHandle(forWritingTo: output)
        defer { try? writer.close() }
        var copied: Int64 = 0
        while true {
            try check()
            guard let data = try reader.read(upToCount: 256 * 1024), !data.isEmpty else { break }
            copied += Int64(data.count)
            guard copied <= size else { throw PhotoLibraryError.invalidFile }
            try writer.write(contentsOf: data)
        }
        try check()
        guard copied == size else { throw PhotoLibraryError.invalidFile }
        files.append(output); bytes += copied; accepted = true
    }
    private static func filename(source: URL, suggestedName: String?, preferredExtension: String?) -> String {
        func valid(_ name: String) -> Bool {
            !name.isEmpty && name != "." && name != ".." && !name.hasPrefix(".") &&
                name.utf8.count <= 200 && name.rangeOfCharacter(from: .controlCharacters) == nil &&
                !name.contains("/") && !name.contains("\\") && !name.contains(":")
        }
        var name = suggestedName.flatMap { valid($0) ? $0 : nil } ?? (valid(source.lastPathComponent) ? source.lastPathComponent : "照片")
        let ext = preferredExtension ?? (source.pathExtension.isEmpty ? nil : source.pathExtension)
        if let ext, !ext.isEmpty {
            let current = (name as NSString).pathExtension
            if current.lowercased() != ext.lowercased() {
                if !current.isEmpty { name = (name as NSString).deletingPathExtension }
                name += "." + ext
            }
        }
        return valid(name) ? name : "照片." + (preferredExtension ?? "img")
    }
}

enum PhotoLibraryError: LocalizedError {
    case invalidFile, tooLarge, unavailable
    var errorDescription: String? {
        switch self {
        case .invalidFile: return "照片文件无效或在读取期间发生变化，请重新选择。"
        case .tooLarge: return "照片导入限单文件 128 MiB、合计 512 MiB、1000 张；未导入本次选择。"
        case .unavailable: return "无法读取所选照片，请确认云端照片已下载后重试。"
        }
    }
}
