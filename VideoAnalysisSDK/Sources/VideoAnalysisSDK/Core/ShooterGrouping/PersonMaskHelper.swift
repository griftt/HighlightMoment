//
//  PersonMaskHelper.swift
//  VideoAnalysisSDK
//
//  基于 Apple Vision 原生人体实例分割（VNGeneratePersonInstanceMaskRequest，macOS 14+ / iOS 17+）：
//  1) 单次推理同时输出去背景前景图、实例掩码缓冲、掩码覆盖率与质心偏移，消除重复调用；
//  2) 支持仅在人体前景 Mask 像素内采样躯干球衣颜色（剔除地板/背景与贴身防守人手臂干扰）；
//  3) 当狭长/偏暗裁剪图无观测时，居中垫中性灰方形画布重试一次，并把结果裁回原始裁剪图坐标系。
//

import Foundation
import CoreGraphics
import CoreImage
import CoreVideo
import Vision

internal struct CenterPersonExtraction {
    let maskedImage: CGImage
    let maskBuffer: CVPixelBuffer
    let chosenInstanceId: Int
    let coverage: Double
    let centerOffset: Double
    /// Vision 返回的实例总数；> 1 表示裁剪图内同时存在多名候选人物
    let maskInstanceCount: Int
    /// 是否因原始裁剪图无观测而改走方形中性灰画布重试
    let maskRetryUsed: Bool
}

internal enum PersonMaskHelper {

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private static let neutralBackgroundCIColor = CIColor(red: 0.45, green: 0.45, blue: 0.45, alpha: 1.0)
    private static let neutralBackgroundCGColor = CGColor(red: 0.45, green: 0.45, blue: 0.45, alpha: 1.0)
    private static let minimumInstanceAreaRatio = 0.03
    private static let minimumTorsoMaskPixels = 8

    /// 方形画布尺寸及原始裁剪图在画布上的像素边界（左上角原点）
    internal struct SquarePaddingLayout: Equatable {
        let side: Int
        let cropBounds: CGRect
    }

    /// 计算方形画布布局：side = max(w, h)，原始裁剪图居中
    static func squarePaddingLayout(width: Int, height: Int) -> SquarePaddingLayout? {
        guard width > 0, height > 0 else { return nil }
        let side = max(width, height)
        let xOffset = (side - width) / 2
        let yOffset = (side - height) / 2
        return SquarePaddingLayout(
            side: side,
            cropBounds: CGRect(x: xOffset, y: yOffset, width: width, height: height)
        )
    }

    /// 将原始裁剪图居中原样绘制到 side×side 的中性灰方形画布；返回合成图与回裁像素边界
    static func makePaddedSquareCanvas(from image: CGImage) -> (image: CGImage, cropBounds: CGRect)? {
        guard let layout = squarePaddingLayout(width: image.width, height: image.height),
              let context = CGContext(
                  data: nil,
                  width: layout.side,
                  height: layout.side,
                  bitsPerComponent: 8,
                  bytesPerRow: layout.side * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        context.interpolationQuality = .high
        context.setFillColor(neutralBackgroundCGColor)
        context.fill(CGRect(x: 0, y: 0, width: layout.side, height: layout.side))
        // CGContext 坐标原点在左下角：左上角偏移 cropBounds.origin 对应绘制矩形 y = side - yOffset - h
        let drawRect = CGRect(
            x: layout.cropBounds.minX,
            y: CGFloat(layout.side) - layout.cropBounds.minY - layout.cropBounds.height,
            width: layout.cropBounds.width,
            height: layout.cropBounds.height
        )
        context.draw(image, in: drawRect)
        guard let padded = context.makeImage() else { return nil }
        return (padded, layout.cropBounds)
    }

    /// 裁剪边界换算为画布归一化区域（左上角原点 0...1）
    static func normalizedCropRect(cropBounds: CGRect, imageWidth: Int, imageHeight: Int) -> CGRect? {
        guard imageWidth > 0, imageHeight > 0 else { return nil }
        let rect = CGRect(
            x: cropBounds.minX / CGFloat(imageWidth),
            y: cropBounds.minY / CGFloat(imageHeight),
            width: cropBounds.width / CGFloat(imageWidth),
            height: cropBounds.height / CGFloat(imageHeight)
        )
        let clamped = rect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !clamped.isNull, clamped.width > 0, clamped.height > 0 else { return nil }
        return clamped
    }

    /// 将 Vision 原始 instanceMask 按归一化区域最近邻裁回原始裁剪图坐标系。
    /// 实例 ID 为离散整数，必须最近邻采样而不能插值，否则取色时 instanceId 匹配会失真。
    static func cropMaskBuffer(
        _ maskBuffer: CVPixelBuffer,
        toNormalizedRect normalizedRect: CGRect,
        outputWidth: Int,
        outputHeight: Int
    ) -> CVPixelBuffer? {
        let clamped = normalizedRect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !clamped.isNull, clamped.width > 0, clamped.height > 0,
              outputWidth > 0, outputHeight > 0 else { return nil }

        let sourceWidth = CVPixelBufferGetWidth(maskBuffer)
        let sourceHeight = CVPixelBufferGetHeight(maskBuffer)
        guard sourceWidth > 0, sourceHeight > 0 else { return nil }

        var outBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        guard CVPixelBufferCreate(
            kCFAllocatorDefault,
            outputWidth,
            outputHeight,
            kCVPixelFormatType_OneComponent8,
            attrs as CFDictionary,
            &outBuffer
        ) == kCVReturnSuccess,
              let outBuffer else { return nil }

        CVPixelBufferLockBaseAddress(maskBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(maskBuffer, .readOnly) }
        CVPixelBufferLockBaseAddress(outBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(outBuffer, []) }
        guard let srcBase = CVPixelBufferGetBaseAddress(maskBuffer),
              let dstBase = CVPixelBufferGetBaseAddress(outBuffer) else { return nil }

        let srcBytesPerRow = CVPixelBufferGetBytesPerRow(maskBuffer)
        let dstBytesPerRow = CVPixelBufferGetBytesPerRow(outBuffer)
        let srcPtr = srcBase.assumingMemoryBound(to: UInt8.self)
        let dstPtr = dstBase.assumingMemoryBound(to: UInt8.self)

        for y in 0..<outputHeight {
            let normalizedY = clamped.minY + CGFloat((Double(y) + 0.5) / Double(outputHeight)) * clamped.height
            let sourceY = min(sourceHeight - 1, max(0, Int(floor(normalizedY * CGFloat(sourceHeight)))))
            let srcRow = srcPtr.advanced(by: sourceY * srcBytesPerRow)
            let dstRow = dstPtr.advanced(by: y * dstBytesPerRow)
            for x in 0..<outputWidth {
                let normalizedX = clamped.minX + CGFloat((Double(x) + 0.5) / Double(outputWidth)) * clamped.width
                let sourceX = min(sourceWidth - 1, max(0, Int(floor(normalizedX * CGFloat(sourceWidth)))))
                dstRow[x] = srcRow[sourceX]
            }
        }
        return outBuffer
    }

    /// 单次 Vision 实例分割推理：选出最居中单人实例，同时返回去背景图、前景掩码与纯度质量指标；
    /// 若原始裁剪图无观测，则在中性灰方形画布上重试一次并裁回原始裁剪图坐标。
    static func extractCenterPerson(from croppedImage: CGImage) -> CenterPersonExtraction? {
        guard #available(macOS 14.0, iOS 17.0, *) else { return nil }
        guard let pass = resolveInstanceMaskPass(for: croppedImage) else { return nil }
        let instances = pass.observation.allInstances
        guard let stats = selectCenterInstanceWithStats(maskBuffer: pass.maskBuffer, instances: instances) else {
            return nil
        }

        let targetSet = IndexSet(integer: stats.instanceId)
        guard let scaledMask = try? pass.observation.generateScaledMaskForImage(
            forInstances: targetSet,
            from: pass.handler
        ) else {
            return nil
        }

        let inputCI = CIImage(cgImage: pass.image)
        let maskCI = CIImage(cvPixelBuffer: scaledMask)
        let extent = inputCI.extent
        let neutralBg = CIImage(color: neutralBackgroundCIColor).cropped(to: extent)

        guard let blend = CIFilter(name: "CIBlendWithMask") else { return nil }
        blend.setValue(inputCI, forKey: kCIInputImageKey)
        blend.setValue(neutralBg, forKey: kCIInputBackgroundImageKey)
        blend.setValue(maskCI, forKey: kCIInputMaskImageKey)

        guard let output = blend.outputImage?.cropped(to: extent),
              let fullMasked = ciContext.createCGImage(output, from: extent) else {
            return nil
        }
        let maskedImage: CGImage
        if pass.retryUsed {
            guard let cropped = fullMasked.cropping(to: pass.cropBounds) else { return nil }
            maskedImage = cropped
        } else {
            maskedImage = fullMasked
        }

        return CenterPersonExtraction(
            maskedImage: maskedImage,
            maskBuffer: pass.maskBuffer,
            chosenInstanceId: stats.instanceId,
            coverage: stats.coverage,
            centerOffset: stats.centerOffset,
            maskInstanceCount: instances.count,
            maskRetryUsed: pass.retryUsed
        )
    }

    /// 兼容接口：对单个人物裁剪图执行原生人体实例分割，仅保留最居中的目标人体实例
    static func applyCenterPersonMask(to croppedImage: CGImage) -> CGImage? {
        extractCenterPerson(from: croppedImage)?.maskedImage
    }

    /// 兼容接口：计算裁剪图内主人体实例的掩码覆盖比例与中心偏移
    static func measureCenterInstanceQuality(in croppedImage: CGImage) -> (coverage: Double, centerOffset: Double)? {
        guard #available(macOS 14.0, iOS 17.0, *) else { return nil }
        guard let pass = resolveInstanceMaskPass(for: croppedImage) else { return nil }
        let instances = pass.observation.allInstances
        guard let stats = selectCenterInstanceWithStats(maskBuffer: pass.maskBuffer, instances: instances) else {
            return nil
        }
        return (stats.coverage, stats.centerOffset)
    }

    /// 仅在人体前景 Mask 像素 ∩ 躯干归一化子区域内采样球衣颜色（剔除背景地板与极亮/极暗噪点后取中位数）
    static func sampleMaskedTorsoColor(
        croppedImage: CGImage,
        maskBuffer: CVPixelBuffer,
        instanceId: Int,
        normalizedTorsoRect: CGRect
    ) -> JerseyColorSample? {
        CVPixelBufferLockBaseAddress(maskBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(maskBuffer, .readOnly) }
        guard let maskBase = CVPixelBufferGetBaseAddress(maskBuffer) else { return nil }

        let mw = CVPixelBufferGetWidth(maskBuffer)
        let mh = CVPixelBufferGetHeight(maskBuffer)
        let maskBPR = CVPixelBufferGetBytesPerRow(maskBuffer)
        guard mw >= 4, mh >= 4 else { return nil }

        // 将裁片缩绘到与 instanceMask 相同分辨率（极快且坐标 1:1 对齐）
        let imgBPR = mw * 4
        var rgba = [UInt8](repeating: 0, count: mh * imgBPR)
        guard let ctx = CGContext(
            data: &rgba,
            width: mw,
            height: mh,
            bitsPerComponent: 8,
            bytesPerRow: imgBPR,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(croppedImage, in: CGRect(x: 0, y: 0, width: mw, height: mh))

        let clamped = normalizedTorsoRect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !clamped.isNull && !clamped.isEmpty else { return nil }

        let x0 = max(0, Int(floor(clamped.minX * CGFloat(mw))))
        let x1 = min(mw, Int(ceil(clamped.maxX * CGFloat(mw))))
        let y0 = max(0, Int(floor(clamped.minY * CGFloat(mh))))
        let y1 = min(mh, Int(ceil(clamped.maxY * CGFloat(mh))))
        guard x1 > x0, y1 > y0 else { return nil }

        let maskPtr = maskBase.assumingMemoryBound(to: UInt8.self)
        var pixels: [(r: Double, g: Double, b: Double, luma: Double)] = []
        pixels.reserveCapacity((x1 - x0) * (y1 - y0))

        for y in y0..<y1 {
            let mRow = maskPtr.advanced(by: y * maskBPR)
            let imgRow = y * imgBPR
            for x in x0..<x1 {
                guard Int(mRow[x]) == instanceId else { continue }
                let off = imgRow + x * 4
                let r = Double(rgba[off]) / 255.0
                let g = Double(rgba[off + 1]) / 255.0
                let b = Double(rgba[off + 2]) / 255.0
                let luma = 0.299 * r + 0.587 * g + 0.114 * b
                pixels.append((r, g, b, luma))
            }
        }
        guard pixels.count >= minimumTorsoMaskPixels else { return nil }

        // 按亮度排序并剔除最暗 10% 与最亮 10%（抑制球衣阴影褶皱与高光/反光印花）
        pixels.sort { $0.luma < $1.luma }
        let trim = pixels.count >= 20 ? (pixels.count / 10) : 0
        let trimmed = pixels[trim..<(pixels.count - trim)]
        guard !trimmed.isEmpty else { return nil }

        let rs = trimmed.map(\.r).sorted()
        let gs = trimmed.map(\.g).sorted()
        let bs = trimmed.map(\.b).sorted()
        let mid = rs.count / 2
        return JerseyColorSample(r: rs[mid], g: gs[mid], b: bs[mid])
    }

    // MARK: - 内部：首次裁剪 + 方形灰底重试

    @available(macOS 14.0, iOS 17.0, *)
    private struct InstanceMaskPass {
        let observation: VNInstanceMaskObservation
        let handler: VNImageRequestHandler
        let image: CGImage
        /// 与原始裁剪图像素 1:1 对齐的实例掩码（重试路径为裁回后的缓冲）
        let maskBuffer: CVPixelBuffer
        /// 原始裁剪图在 `image` 中的像素边界（仅重试路径非全图）
        let cropBounds: CGRect
        let retryUsed: Bool
    }

    /// 先直接对原始裁剪图推理；仅当无观测/无实例时，在方形中性灰画布上重试一次。
    @available(macOS 14.0, iOS 17.0, *)
    private static func resolveInstanceMaskPass(for croppedImage: CGImage) -> InstanceMaskPass? {
        guard croppedImage.width > 0, croppedImage.height > 0 else { return nil }
        let fullCropBounds = CGRect(
            x: 0,
            y: 0,
            width: CGFloat(croppedImage.width),
            height: CGFloat(croppedImage.height)
        )
        if let direct = runInstanceMaskPass(
            on: croppedImage,
            cropBounds: fullCropBounds,
            retryUsed: false,
            needsCroppedMaskBuffer: false
        ) {
            return direct
        }
        guard let padded = makePaddedSquareCanvas(from: croppedImage) else { return nil }
        return runInstanceMaskPass(
            on: padded.image,
            cropBounds: padded.cropBounds,
            retryUsed: true,
            needsCroppedMaskBuffer: true
        )
    }

    @available(macOS 14.0, iOS 17.0, *)
    private static func runInstanceMaskPass(
        on image: CGImage,
        cropBounds: CGRect,
        retryUsed: Bool,
        needsCroppedMaskBuffer: Bool
    ) -> InstanceMaskPass? {
        let request = VNGeneratePersonInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let observation = request.results?.first else { return nil }
        let instances = observation.allInstances
        guard !instances.isEmpty else { return nil }

        let maskBuffer: CVPixelBuffer
        if needsCroppedMaskBuffer {
            guard let normalizedRect = normalizedCropRect(
                cropBounds: cropBounds,
                imageWidth: image.width,
                imageHeight: image.height
            ), let cropped = cropMaskBuffer(
                observation.instanceMask,
                toNormalizedRect: normalizedRect,
                outputWidth: Int(cropBounds.width),
                outputHeight: Int(cropBounds.height)
            ) else {
                return nil
            }
            maskBuffer = cropped
        } else {
            // 原始裁剪图路径保持与旧版完全一致：直接复用 Vision 原始 instanceMask
            maskBuffer = observation.instanceMask
        }

        return InstanceMaskPass(
            observation: observation,
            handler: handler,
            image: image,
            maskBuffer: maskBuffer,
            cropBounds: cropBounds,
            retryUsed: retryUsed
        )
    }

    private static func selectCenterInstanceWithStats(
        maskBuffer: CVPixelBuffer,
        instances: IndexSet
    ) -> (instanceId: Int, coverage: Double, centerOffset: Double)? {
        CVPixelBufferLockBaseAddress(maskBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(maskBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(maskBuffer) else { return nil }

        let w = CVPixelBufferGetWidth(maskBuffer)
        let h = CVPixelBufferGetHeight(maskBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(maskBuffer)
        guard w > 0, h > 0 else { return nil }

        let ptr = base.assumingMemoryBound(to: UInt8.self)
        var counts: [Int: Int] = [:]
        var sumX: [Int: Double] = [:]
        var sumY: [Int: Double] = [:]

        // 步长 2 采样即可精准估算面积与质心，速度提升 4 倍
        for y in stride(from: 0, to: h, by: 2) {
            let row = ptr.advanced(by: y * bytesPerRow)
            for x in stride(from: 0, to: w, by: 2) {
                let id = Int(row[x])
                guard id > 0, instances.contains(id) else { continue }
                counts[id, default: 0] += 1
                sumX[id, default: 0] += Double(x) / Double(w)
                sumY[id, default: 0] += Double(y) / Double(h)
            }
        }

        let totalSampled = Double(max(1, ((w + 1) / 2) * ((h + 1) / 2)))
        var best: (id: Int, score: Double, coverage: Double, offset: Double)?
        for (id, c) in counts {
            let areaRatio = Double(c) / totalSampled
            guard areaRatio >= minimumInstanceAreaRatio else { continue }
            let cx = (sumX[id] ?? 0) / Double(c)
            let cy = (sumY[id] ?? 0) / Double(c)
            let offset = hypot(cx - 0.5, cy - 0.5)
            // 优先选质心靠近裁剪中心且面积充足的实例
            let score = offset - min(0.15, areaRatio * 0.35)
            if best == nil || score < best!.score {
                best = (id, score, areaRatio, offset)
            }
        }
        if let best {
            return (best.id, best.coverage, best.offset)
        }
        // 兜底：若实例面积全 < 阈值，取像素数最多的实例
        guard let fallback = counts.max(by: { $0.value < $1.value }) else { return nil }
        let c = fallback.value
        let areaRatio = Double(c) / totalSampled
        let cx = (sumX[fallback.key] ?? 0) / Double(c)
        let cy = (sumY[fallback.key] ?? 0) / Double(c)
        return (fallback.key, areaRatio, hypot(cx - 0.5, cy - 0.5))
    }
}
