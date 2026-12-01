import Foundation

struct CommentPhotoAttachment: Identifiable, @unchecked Sendable {
    let id = UUID()
    let file: URL
    let contentType: String
    let byteCount: Int64
    let alt: String
    // Retain both the picker's originals and any converted copies through send/retry.
    let owner: CommentPhotoFiles
}

final class CommentPhotoFiles: @unchecked Sendable {
    let selection: PhotoLibrarySelection
    let directory: URL
    init(_ selection: PhotoLibrarySelection) throws {
        self.selection = selection
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("RepoPocket-comment-photos-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: directory) }
}

enum CommentPhotoRules {
    static let maximumBytes: Int64 = 10 * 1024 * 1024
    static let maximumURLBytes = 512
    static let permissionHelp = "上传照片需要此仓库的写入权限，仍可发送文字评论。"
    static let contentTypes = ["image/png", "image/jpeg", "image/gif", "image/webp"]
    static func uploadURL(repositoryID: Int, name: String, contentType: String) throws -> URL {
        guard repositoryID > 0, !name.isEmpty, contentTypes.contains(contentType) else {
            throw AppError(text: "照片上传目标或文件类型无效。")
        }
        var parts = URLComponents(string: "https://uploads.github.com/user-attachments/assets")!
        parts.queryItems = [.init(name: "name", value: name), .init(name: "content_type", value: contentType),
                            .init(name: "repository_id", value: String(repositoryID))]
        guard let url = parts.url else { throw AppError(text: "无法创建照片上传地址。") }
        return url
    }
    static func validatedAssetURL(_ value: String) throws -> String {
        guard value.utf8.count <= maximumURLBytes,
              let parts = URLComponents(string: value), parts.scheme == "https", parts.host == "github.com",
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.port == nil || parts.port == 443, parts.percentEncodedPath == parts.path else {
            throw AppError(text: "GitHub 未返回有效的原生照片附件地址，未发送评论。")
        }
        let path = parts.path.split(separator: "/", omittingEmptySubsequences: false)
        guard path.count == 4, path[0].isEmpty, path[1] == "user-attachments", path[2] == "assets",
              !path[3].isEmpty, path[3].utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) else {
            throw AppError(text: "GitHub 未返回有效的原生照片附件地址，未发送评论。")
        }
        return value
    }
    static func markdown(alt: String, url: String) -> String {
        let safe = alt.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
            .replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        return "![" + safe + "](" + url + ")"
    }
    static func appending(_ markdown: String, to text: String) -> String {
        text.isEmpty ? markdown : text + "\n\n" + markdown
    }
    static func reservedText(_ text: String, photos: [CommentPhotoAttachment]) -> String {
        let prefix = "https://github.com/user-attachments/assets/"
        let placeholder = prefix + String(repeating: "a", count: maximumURLBytes - prefix.utf8.count)
        var result = text
        for photo in photos {
            if !result.isEmpty { result += "\n\n" }
            result += markdown(alt: photo.alt, url: placeholder)
        }
        return result
    }
}
