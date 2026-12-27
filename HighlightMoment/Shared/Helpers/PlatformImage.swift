//
//  PlatformImage.swift
//  HighlightMoment
//
//  双端图像抽象：统一 PlatformImage 类型别名、CoreGraphics 180° 旋转工具与双端 AvatarImageCache。
//

import CoreGraphics
import Foundation
import SwiftUI
#if os(macOS)
import AppKit
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformImage = UIImage
#endif

extension PlatformImage {
    /// 由 CGImage 构造跨平台图像
    static func from(cgImage: CGImage) -> PlatformImage {
        #if os(macOS)
        return NSImage(cgImage: cgImage, size: CGSize(width: cgImage.width, height: cgImage.height))
        #else
        return UIImage(cgImage: cgImage)
        #endif
    }

    /// 提取底层 CGImage
    var platformCGImage: CGImage? {
        #if os(macOS)
        var rect = CGRect(origin: .zero, size: size)
        return cgImage(forProposedRect: &rect, context: nil, hints: nil)
        #else
        return cgImage
        #endif
    }

    /// 编码为 JPEG 数据，供缩略图磁盘缓存复用
    func jpegEncodedData(compressionQuality: CGFloat = 0.82) -> Data? {
        #if os(macOS)
        guard let tiff = tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(
            using: .jpeg,
            properties: [.compressionFactor: compressionQuality]
        )
        #else
        return jpegData(compressionQuality: compressionQuality)
        #endif
    }

    /// 使用 CoreGraphics 将图像旋转 180°（线程安全，不依赖 AppKit/UIKit 绘制上下文）
    func rotated180() -> PlatformImage {
        guard let cgImage = platformCGImage,
              let rotated = Self.rotateCGImage180(cgImage) else {
            return self
        }
        return PlatformImage.from(cgImage: rotated)
    }

    /// CoreGraphics 180° 旋转底层实现
    static func rotateCGImage180(_ cgImage: CGImage) -> CGImage? {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }

        let colorSpace: CGColorSpace
        if let srcSpace = cgImage.colorSpace, srcSpace.model == .rgb {
            colorSpace = srcSpace
        } else {
            colorSpace = CGColorSpaceCreateDeviceRGB()
        }
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Big.rawValue

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        context.translateBy(x: CGFloat(width), y: CGFloat(height))
        context.rotate(by: .pi)
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}

extension Image {
    init(platformImage: PlatformImage) {
        #if os(macOS)
        self.init(nsImage: platformImage)
        #else
        self.init(uiImage: platformImage)
        #endif
    }
}

/// 球员头像内存缓存：按 path + mtime 复用已解码的 PlatformImage，避免滚动与重绘时主线程反复读盘解码。
enum AvatarImageCache {
    private static let cache: NSCache<NSString, PlatformImage> = {
        let c = NSCache<NSString, PlatformImage>()
        c.countLimit = 160
        return c
    }()

    static func image(atPath path: String) -> PlatformImage? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let mtime = (attrs?[.modificationDate] as? Date).map { Int($0.timeIntervalSince1970) } ?? 0
        let key = "\(path)|\(mtime)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let image = PlatformImage(contentsOfFile: path) else { return nil }
        #if os(macOS)
        var rect = CGRect(origin: .zero, size: image.size)
        _ = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        #endif
        cache.setObject(image, forKey: key)
        return image
    }

    static func removeAll() {
        cache.removeAllObjects()
    }
}
