import CoreGraphics
import Foundation
import Testing
@testable import HighlightMoment

struct PlatformImageTests {
    private struct RGBA: Equatable {
        let r: UInt8
        let g: UInt8
        let b: UInt8
        let a: UInt8
    }

    /// 构造一张 RGBA 像素图（行序从顶到底，方便断言四角朝向）
    private func makeTestCGImage(width: Int, height: Int, pixels: [RGBA]) -> CGImage {
        precondition(pixels.count == width * height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for idx in 0..<pixels.count {
            let p = pixels[idx]
            bytes[idx * 4] = p.r
            bytes[idx * 4 + 1] = p.g
            bytes[idx * 4 + 2] = p.b
            bytes[idx * 4 + 3] = p.a
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Big.rawValue
        let ctx = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        )!
        return ctx.makeImage()!
    }

    /// 读取 CGImage 中 (x, y)（以左上角为原点）处的 RGBA 像素
    private func pixel(in image: CGImage, x: Int, y: Int) -> RGBA {
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Big.rawValue
        let ctx = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        )!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let offset = (y * width + x) * 4
        return RGBA(
            r: bytes[offset],
            g: bytes[offset + 1],
            b: bytes[offset + 2],
            a: bytes[offset + 3]
        )
    }

    @Test("CoreGraphics 180° 旋转保持非正方形尺寸并翻转四角像素朝向")
    func rotate180PreservesSizeAndFlipsOrientation() throws {
        let red = RGBA(r: 255, g: 0, b: 0, a: 255)
        let green = RGBA(r: 0, g: 255, b: 0, a: 255)
        let blue = RGBA(r: 0, g: 0, b: 255, a: 255)
        let yellow = RGBA(r: 255, g: 255, b: 0, a: 255)
        let white = RGBA(r: 255, g: 255, b: 255, a: 255)

        // 4x2 非正方形图：
        // 行 0 (顶): [red, white, white, green]
        // 行 1 (底): [blue, white, white, yellow]
        let source = makeTestCGImage(
            width: 4,
            height: 2,
            pixels: [
                red, white, white, green,
                blue, white, white, yellow
            ]
        )

        let rotated = try #require(PlatformImage.rotateCGImage180(source))
        #expect(rotated.width == 4)
        #expect(rotated.height == 2)

        // 旋转 180° 后：左上=yellow，右上=blue，左下=green，右下=red
        #expect(pixel(in: rotated, x: 0, y: 0) == yellow)
        #expect(pixel(in: rotated, x: 3, y: 0) == blue)
        #expect(pixel(in: rotated, x: 0, y: 1) == green)
        #expect(pixel(in: rotated, x: 3, y: 1) == red)

        // 再旋转 180°（共 360°）还原原始朝向
        let restored = try #require(PlatformImage.rotateCGImage180(rotated))
        #expect(pixel(in: restored, x: 0, y: 0) == red)
        #expect(pixel(in: restored, x: 3, y: 0) == green)
        #expect(pixel(in: restored, x: 0, y: 1) == blue)
        #expect(pixel(in: restored, x: 3, y: 1) == yellow)
    }

    @Test("PlatformImage.rotated180 与 ProcessingViewModel.rotateImage180 结果一致")
    func platformImageRotated180MatchesViewModel() throws {
        let red = RGBA(r: 255, g: 0, b: 0, a: 255)
        let blue = RGBA(r: 0, g: 0, b: 255, a: 255)
        let sourceCG = makeTestCGImage(width: 2, height: 1, pixels: [red, blue])
        let sourceImage = PlatformImage.from(cgImage: sourceCG)

        let rotatedViaHelper = sourceImage.rotated180()
        let rotatedViaVM = ProcessingViewModel.rotateImage180(sourceImage)

        let cg1 = try #require(rotatedViaHelper.platformCGImage)
        let cg2 = try #require(rotatedViaVM.platformCGImage)
        #expect(cg1.width == 2 && cg1.height == 1)
        #expect(cg2.width == 2 && cg2.height == 1)
        #expect(pixel(in: cg1, x: 0, y: 0) == blue)
        #expect(pixel(in: cg1, x: 1, y: 0) == red)
        #expect(pixel(in: cg2, x: 0, y: 0) == blue)
        #expect(pixel(in: cg2, x: 1, y: 0) == red)
    }

    @Test("AvatarImageCache 命中缓存、支持 mtime 失效与清空")
    func avatarImageCacheReadHitAndInvalidate() throws {
        AvatarImageCache.removeAll()
        defer { AvatarImageCache.removeAll() }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PlatformImageTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 不存在的路径返回 nil
        let missingPath = tempDir.appendingPathComponent("missing.jpg").path
        #expect(AvatarImageCache.image(atPath: missingPath) == nil)

        // 写入第一版 4x4 图像
        let avatarURL = tempDir.appendingPathComponent("avatar.jpg")
        let img1 = PlatformImage.from(
            cgImage: makeTestCGImage(
                width: 4,
                height: 4,
                pixels: Array(repeating: RGBA(r: 255, g: 120, b: 0, a: 255), count: 16)
            )
        )
        let data1 = try #require(img1.jpegEncodedData(compressionQuality: 0.9))
        try data1.write(to: avatarURL)

        let first = try #require(AvatarImageCache.image(atPath: avatarURL.path))
        let second = try #require(AvatarImageCache.image(atPath: avatarURL.path))
        // 同路径同 mtime 命中内存缓存，返回同一对象实例
        #expect(first === second)

        // 覆盖写入第二版 8x8 图像并显式推进 mtime，应触发重新解码
        let img2 = PlatformImage.from(
            cgImage: makeTestCGImage(
                width: 8,
                height: 8,
                pixels: Array(repeating: RGBA(r: 0, g: 180, b: 255, a: 255), count: 64)
            )
        )
        let data2 = try #require(img2.jpegEncodedData(compressionQuality: 0.9))
        try data2.write(to: avatarURL)
        let bumpedDate = Date().addingTimeInterval(5)
        try FileManager.default.setAttributes(
            [.modificationDate: bumpedDate],
            ofItemAtPath: avatarURL.path
        )

        let updated = try #require(AvatarImageCache.image(atPath: avatarURL.path))
        #expect(updated !== first)
        let updatedCG = try #require(updated.platformCGImage)
        #expect(updatedCG.width == 8 && updatedCG.height == 8)

        // 清空缓存后再次读取返回新对象
        AvatarImageCache.removeAll()
        let reloaded = try #require(AvatarImageCache.image(atPath: avatarURL.path))
        #expect(reloaded !== updated)
    }
}
