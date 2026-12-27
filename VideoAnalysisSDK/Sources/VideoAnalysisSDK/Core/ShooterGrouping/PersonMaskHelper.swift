//
//  PersonMaskHelper.swift
//  VideoAnalysisSDK
//
//  基于 Apple Vision 原生人体实例分割（VNGeneratePersonInstanceMaskRequest，macOS 14+ / iOS 17+）：
//  1) 单次推理同时输出去背景前景图、实例掩码缓冲、掩码覆盖率与质心偏移，消除重复调用；
//  2) 支持仅在人体前景 Mask 像素内采样躯干球衣颜色（剔除地板/背景与贴身防守人手臂干扰）。
//

import Foundation
import CoreGraphics
import CoreImage
import Vision

internal struct CenterPersonExtraction {
    let maskedImage: CGImage
    let maskBuffer: CVPixelBuffer
    let chosenInstanceId: Int
    let coverage: Double
    let centerOffset: Double
}

internal enum PersonMaskHelper {

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// 单次 Vision 实例分割推理：选出最居中单人实例，同时返回去背景图、前景掩码与纯度质量指标
    static func extractCenterPerson(from croppedImage: CGImage) -> CenterPersonExtraction? {
        guard #available(macOS 14.0, iOS 17.0, *) else { return nil }
        let request = VNGeneratePersonInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: croppedImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let observation = request.results?.first else { return nil }
        let instances = observation.allInstances
        guard !instances.isEmpty else { return nil }

        guard let stats = selectCenterInstanceWithStats(observation: observation, instances: instances) else {
            return nil
        }

        let targetSet = IndexSet(integer: stats.instanceId)
        guard let scaledMask = try? observation.generateScaledMaskForImage(
            forInstances: targetSet,
            from: handler
        ) else {
            return nil
        }

        let inputCI = CIImage(cgImage: croppedImage)
        let maskCI = CIImage(cvPixelBuffer: scaledMask)
        let extent = inputCI.extent
        let neutralBg = CIImage(color: CIColor(red: 0.45, green: 0.45, blue: 0.45, alpha: 1.0))
            .cropped(to: extent)

        guard let blend = CIFilter(name: "CIBlendWithMask") else { return nil }
        blend.setValue(inputCI, forKey: kCIInputImageKey)
        blend.setValue(neutralBg, forKey: kCIInputBackgroundImageKey)
        blend.setValue(maskCI, forKey: kCIInputMaskImageKey)

        guard let output = blend.outputImage?.cropped(to: extent),
              let maskedCG = ciContext.createCGImage(output, from: extent) else {
            return nil
        }

        return CenterPersonExtraction(
            maskedImage: maskedCG,
            maskBuffer: observation.instanceMask,
            chosenInstanceId: stats.instanceId,
            coverage: stats.coverage,
            centerOffset: stats.centerOffset
        )
    }

    /// 兼容接口：对单个人物裁剪图执行原生人体实例分割，仅保留最居中的目标人体实例
    static func applyCenterPersonMask(to croppedImage: CGImage) -> CGImage? {
        extractCenterPerson(from: croppedImage)?.maskedImage
    }

    /// 兼容接口：计算裁剪图内主人体实例的掩码覆盖比例与中心偏移
    static func measureCenterInstanceQuality(in croppedImage: CGImage) -> (coverage: Double, centerOffset: Double)? {
        guard #available(macOS 14.0, iOS 17.0, *) else { return nil }
        let request = VNGeneratePersonInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: croppedImage, options: [:])
        guard (try? handler.perform([request])) != nil,
              let observation = request.results?.first,
              !observation.allInstances.isEmpty,
              let stats = selectCenterInstanceWithStats(observation: observation, instances: observation.allInstances) else {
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
        guard pixels.count >= 8 else { return nil }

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

    @available(macOS 14.0, iOS 17.0, *)
    private static func selectCenterInstanceWithStats(
        observation: VNInstanceMaskObservation,
        instances: IndexSet
    ) -> (instanceId: Int, coverage: Double, centerOffset: Double)? {
        let maskBuffer = observation.instanceMask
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
            guard areaRatio >= 0.03 else { continue }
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
        // 兜底：若实例面积全 < 0.03，取像素数最多的实例
        guard let fallback = counts.max(by: { $0.value < $1.value }) else { return nil }
        let c = fallback.value
        let areaRatio = Double(c) / totalSampled
        let cx = (sumX[fallback.key] ?? 0) / Double(c)
        let cy = (sumY[fallback.key] ?? 0) / Double(c)
        return (fallback.key, areaRatio, hypot(cx - 0.5, cy - 0.5))
    }
}
