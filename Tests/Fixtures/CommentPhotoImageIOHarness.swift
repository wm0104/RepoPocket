import Foundation
import ImageIO
import UniformTypeIdentifiers

@main private struct ImageIOPhotoTests {
    static func expect(_ value: @autoclosure () throws -> Bool) rethrows { let result = try value(); precondition(result) }
    static func image(width: Int = 32, height: Int = 20, noise: Bool = false) -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        var seed: UInt64 = 0x1234abcd
        for index in stride(from: 0, to: bytes.count, by: 4) {
            for channel in 0..<3 {
                seed = seed &* 6364136223846793005 &+ 1
                bytes[index + channel] = noise ? UInt8(truncatingIfNeeded: seed >> 32) : UInt8(40 + channel * 70)
            }
            bytes[index + 3] = 255
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
    static func write(_ image: CGImage, type: UTType, file: URL, orientation: Int = 1) {
        let destination = CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, 1, nil)!
        let properties: [CFString: Any] = [kCGImagePropertyOrientation: orientation,
            kCGImageDestinationLossyCompressionQuality: 0.92,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 1]]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        precondition(CGImageDestinationFinalize(destination))
    }
    static func selection(_ file: URL) throws -> PhotoLibrarySelection {
        let batch = try PhotoLibrarySelection()
        try batch.copy(file, suggestedName: file.lastPathComponent, preferredExtension: file.pathExtension, check: {})
        return batch
    }
    static func prepared(_ file: URL) throws -> CommentPhotoAttachment {
        try CommentPhotoPreparation.prepare(selection(file))[0]
    }
    static func rejected(_ file: URL) -> String {
        do { _ = try prepared(file); preconditionFailure("Invalid/oversize image accepted: \(file)") }
        catch { return error.localizedDescription }
    }
    static func size(_ file: URL) throws -> Int64 {
        (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as! NSNumber).int64Value
    }
    static func main() throws {
        let manager = FileManager.default
        let base = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: base) }
        let pixels = image()
        for (type, mime) in [(UTType.png, "image/png"), (.jpeg, "image/jpeg"), (.gif, "image/gif")] {
            let input = base.appendingPathComponent("original." + type.preferredFilenameExtension!)
            write(pixels, type: type, file: input)
            let bytes = try Data(contentsOf: input), photo = try prepared(input)
            precondition(photo.contentType == mime && photo.byteCount == Int64(bytes.count))
            try expect(try Data(contentsOf: photo.file) == bytes)
        }
        let webP = base.appendingPathComponent("original.webp")
        let webPBytes = Data(base64Encoded: "UklGRjgAAABXRUJQVlA4ICwAAABwAQCdASoCAAMAAUAmJaACdAFAAAD+71EsYsPDa//y0L//LQv/8tC/5JwAAA==")!
        try webPBytes.write(to: webP)
        let webPPhoto = try prepared(webP)
        precondition(webPPhoto.contentType == "image/webp")
        try expect(try Data(contentsOf: webPPhoto.file) == webPBytes)

        // Read the actual UTI, irrespective of the path extension.
        let mislabeled = base.appendingPathComponent("actual-png.jpg")
        write(pixels, type: .png, file: mislabeled)
        try expect(try prepared(mislabeled).contentType == "image/png")
        let invalid = base.appendingPathComponent("invalid.png")
        try Data("not an image".utf8).write(to: invalid)
        precondition(rejected(invalid).contains("解码"))
        try Data(contentsOf: mislabeled).prefix(24).write(to: invalid)
        precondition(rejected(invalid).contains("解码"))

        // The 10 MiB boundary is inclusive and supported images retain their original bytes.
        let exact = base.appendingPathComponent("exact.jpg")
        write(pixels, type: .jpeg, file: exact)
        let handle = try FileHandle(forWritingTo: exact)
        try handle.truncate(atOffset: UInt64(CommentPhotoRules.maximumBytes)); try handle.close()
        let exactPhoto = try prepared(exact)
        precondition(exactPhoto.byteCount == CommentPhotoRules.maximumBytes)
        let oversized = try FileHandle(forWritingTo: exact)
        try oversized.truncate(atOffset: UInt64(CommentPhotoRules.maximumBytes + 1)); try oversized.close()
        precondition(rejected(exact).contains("10 MiB"))

        // An input above 10 MiB can convert to an allowed JPEG. Do not reject its source size.
        let tiff = base.appendingPathComponent("large-source.tiff")
        write(image(width: 2048, height: 2048), type: .tiff, file: tiff, orientation: 6)
        try expect(try size(tiff) > CommentPhotoRules.maximumBytes)
        var converted: CommentPhotoAttachment? = try prepared(tiff)
        let convertedFile = converted!.file, convertedDirectory = converted!.owner.directory
        precondition(converted!.contentType == "image/jpeg" && converted!.byteCount <= CommentPhotoRules.maximumBytes)
        let source = CGImageSourceCreateWithURL(convertedFile as CFURL, nil)!
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
        precondition((properties[kCGImagePropertyPixelWidth] as! NSNumber).intValue == 2048)
        precondition((properties[kCGImagePropertyPixelHeight] as! NSNumber).intValue == 2048)
        precondition((properties[kCGImagePropertyOrientation] as! NSNumber).intValue == 6)
        converted = nil
        precondition(!manager.fileExists(atPath: convertedDirectory.path) && manager.fileExists(atPath: tiff.path))
        let rotated = base.appendingPathComponent("rotated.tiff")
        write(pixels, type: .tiff, file: rotated, orientation: 6)
        let rotatedJPEG = try prepared(rotated)
        let rotatedSource = CGImageSourceCreateWithURL(rotatedJPEG.file as CFURL, nil)!
        let rotatedProperties = CGImageSourceCopyPropertiesAtIndex(rotatedSource, 0, nil) as! [CFString: Any]
        precondition((rotatedProperties[kCGImagePropertyPixelWidth] as! NSNumber).intValue == 32)
        precondition((rotatedProperties[kCGImagePropertyPixelHeight] as! NSNumber).intValue == 20)
        precondition((rotatedProperties[kCGImagePropertyOrientation] as! NSNumber).intValue == 6)

        let before = Set(try manager.contentsOfDirectory(atPath: manager.temporaryDirectory.path).filter { $0.hasPrefix("RepoPocket-comment-photos-") })
        let partial = try selection(rotated)
        try partial.copy(invalid, suggestedName: "invalid.png", preferredExtension: "png", check: {})
        do { _ = try CommentPhotoPreparation.prepare(partial); preconditionFailure("Partial invalid batch accepted") } catch {}
        let after = Set(try manager.contentsOfDirectory(atPath: manager.temporaryDirectory.path).filter { $0.hasPrefix("RepoPocket-comment-photos-") })
        precondition(after == before, "A failed batch must remove its already converted copies")

        let heic = base.appendingPathComponent("camera.heic")
        if (CGImageDestinationCopyTypeIdentifiers() as! [String]).contains(UTType.heic.identifier) {
            write(pixels, type: .heic, file: heic, orientation: 8)
            let jpeg = try prepared(heic)
            precondition(jpeg.contentType == "image/jpeg")
            let source = CGImageSourceCreateWithURL(jpeg.file as CFURL, nil)!
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
            precondition((properties[kCGImagePropertyOrientation] as! NSNumber).intValue == 8)
            precondition((properties[kCGImagePropertyPixelWidth] as! NSNumber).intValue == 32)
            precondition((properties[kCGImagePropertyPixelHeight] as! NSNumber).intValue == 20)
        }
        // High-entropy TIFF remains too large at the specified JPEG quality: fail clearly and clean the batch.
        let noisy = base.appendingPathComponent("too-large-after-conversion.tiff")
        write(image(width: 4096, height: 4096, noise: true), type: .tiff, file: noisy)
        precondition(rejected(noisy).contains("转换 JPEG 后超过 10 MiB"))
        print("PASS ImageIO PNG/JPEG/GIF/WebP original bytes, actual type, invalid input, inclusive 10MiB, large-source TIFF/HEIC conversion, dimensions/orientation and converted-file cleanup")
    }
}
