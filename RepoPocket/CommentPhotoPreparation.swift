import Foundation
import ImageIO
import UniformTypeIdentifiers

enum CommentPhotoPreparation {
    // This entire operation runs off MainActor, including ImageIO decoding/encoding.
    static func prepare(_ selection: PhotoLibrarySelection) throws -> [CommentPhotoAttachment] {
        let owner = try CommentPhotoFiles(selection)
        return try selection.files.enumerated().map { index, file in
            try Task.checkCancellation()
            let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            guard attrs[.type] as? FileAttributeType == .typeRegular, size > 0 else {
                throw AppError(text: "照片 \(file.lastPathComponent) 无效，请重新选择。")
            }
            guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let identifier = CGImageSourceGetType(source) as String?, let type = UTType(identifier), type.conforms(to: .image),
                  CGImageSourceGetCount(source) > 0, CGImageSourceGetStatus(source) == .statusComplete,
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else {
                throw AppError(text: "无法解码照片 \(file.lastPathComponent)，未加入本次选择。")
            }
            try Task.checkCancellation()
            let accepted = [UTType.png.identifier: "image/png", UTType.jpeg.identifier: "image/jpeg",
                            UTType.gif.identifier: "image/gif", UTType.webP.identifier: "image/webp"]
            let alt = (file.deletingPathExtension().lastPathComponent).replacingOccurrences(of: ".", with: " ")
            if let contentType = accepted[identifier] {
                guard size <= CommentPhotoRules.maximumBytes else {
                    throw AppError(text: "照片 \(file.lastPathComponent) 超过 10 MiB，未加入本次选择。")
                }
                return CommentPhotoAttachment(file: file, contentType: contentType, byteCount: size, alt: alt, owner: owner)
            }
            // Preserve the full pixel dimensions and EXIF visual orientation, without a thumbnail resize.
            let stem = file.deletingPathExtension().lastPathComponent
            let output = owner.directory.appendingPathComponent("\(index + 1)-" + stem + ".jpg")
            guard let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
                throw AppError(text: "无法准备 JPEG 照片。")
            }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let orientation = properties?[kCGImagePropertyOrientation] as? NSNumber ?? 1
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.92,
                                                          kCGImagePropertyOrientation: orientation] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw AppError(text: "照片转换 JPEG 失败，请重新选择。") }
            try Task.checkCancellation()
            let converted = try FileManager.default.attributesOfItem(atPath: output.path)
            let bytes = (converted[.size] as? NSNumber)?.int64Value ?? 0
            guard bytes > 0, bytes <= CommentPhotoRules.maximumBytes else {
                throw AppError(text: "照片 \(file.lastPathComponent) 转换 JPEG 后超过 10 MiB，请选择较小的照片。")
            }
            return CommentPhotoAttachment(file: output, contentType: "image/jpeg", byteCount: bytes, alt: alt, owner: owner)
        }
    }
}
