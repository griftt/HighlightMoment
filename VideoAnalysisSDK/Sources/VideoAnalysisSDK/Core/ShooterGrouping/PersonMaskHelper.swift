//
//  PersonMaskHelper.swift
//  VideoAnalysisSDK
//
//  基于 Apple Vision 原生人体实例分割（VNGeneratePersonInstanceMaskRequest，macOS 14+ / iOS 17+）：
//  1) 方案 A（精准抠图去背景）：从射手裁片中挑选最贴近中心的单个人体实例 Mask，将背景与贴身防守人置为中性灰，提纯 OSNet 特征；
//  2) 方案 B（片段内掩码追踪）：在出手窗口内计算人体实例掩码重心与掩码纯度，辅助跨帧锁定射手轨迹、抑制篮下混战 ID 跳变。
//

import Foundation
import CoreGraphics
import CoreImage
import Vision

internal enum PersonMaskHelper {

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// 对单个人物裁剪图执行原生人体实例分割，仅保留最居中的目标人体实例，其余区域填充中性灰（ImageNet/OSNet 均值附近）
    static func applyCenterPersonMask(to croppedImage: CGImage) -> CGImage? {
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

        // 挑选质心最接近裁剪框中心 (0.5, 0.5) 的单个人体实例，剥离边缘入镜的贴身防守人
        let chosenInstance: Int
        if instances.count == 1, let only = instances.first {
            chosenInstance = only
        } else {
            chosenInstance = selectCenterInstance(observation: observation, instances: instances) ?? instances.first!
        }

        let targetSet = IndexSet(integer: chosenInstance)
        guard let maskBuffer = try? observation.generateScaledMaskForImage(
            forInstances: targetSet,
            from: handler
        ) else {
            return nil
        }

        let inputCI = CIImage(cgImage: croppedImage)
        let maskCI = CIImage(cvPixelBuffer: maskBuffer)
        let extent = inputCI.extent
        let neutralBg = CIImage(color: CIColor(red: 0.45, green: 0.45, blue: 0.45, alpha: 1.0))
            .cropped(to: extent)

        guard let blend = CIFilter(name: "CIBlendWithMask") else { return nil }
        blend.setValue(inputCI, forKey: kCIInputImageKey)
        blend.setValue(neutralBg, forKey: kCIInputBackgroundImageKey)
        blend.setValue(maskCI, forKey: kCIInputMaskImageKey)

        guard let output = blend.outputImage?.cropped(to: extent) else { return nil }
        return ciContext.createCGImage(output, from: extent)
    }

    /// 计算裁剪图内主人体实例的掩码覆盖比例与水平偏移，供方案 B 片段内掩码追踪评估帧纯度与身份一致性
    static func measureCenterInstanceQuality(in croppedImage: CGImage) -> (coverage: Double, centerOffset: Double)? {
        guard #available(macOS 14.0, iOS 17.0, *) else { return nil }
        let request = VNGeneratePersonInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: croppedImage, options: [:])
        guard (try? handler.perform([request])) != nil,
              let observation = request.results?.first,
              !observation.allInstances.isEmpty else {
            return nil
        }
        let maskBuffer = observation.instanceMask
        CVPixelBufferLockBaseAddress(maskBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(maskBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(maskBuffer) else { return nil }

        let w = CVPixelBufferGetWidth(maskBuffer)
        let h = CVPixelBufferGetHeight(maskBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(maskBuffer)
        guard w > 0, h > 0 else { return nil }

        let chosen = selectCenterInstance(observation: observation, instances: observation.allInstances)
            ?? observation.allInstances.first!
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        var count = 0
        var sumX = 0.0
        var sumY = 0.0
        for y in 0..<h {
            let row = ptr.advanced(by: y * bytesPerRow)
            for x in 0..<w {
                if Int(row[x]) == chosen {
                    count += 1
                    sumX += Double(x) / Double(w)
                    sumY += Double(y) / Double(h)
                }
            }
        }
        guard count > 0 else { return nil }
        let coverage = Double(count) / Double(w * h)
        let cx = sumX / Double(count)
        let cy = sumY / Double(count)
        let offset = hypot(cx - 0.5, cy - 0.5)
        return (coverage, offset)
    }

    @available(macOS 14.0, iOS 17.0, *)
    private static func selectCenterInstance(
        observation: VNInstanceMaskObservation,
        instances: IndexSet
    ) -> Int? {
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

        // 步长 2 采样即可精准估算质心，速度提升 4 倍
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

        let totalSampled = Double(max(1, (w / 2) * (h / 2)))
        var bestId: Int?
        var bestScore = Double.infinity
        for (id, c) in counts {
            let areaRatio = Double(c) / totalSampled
            guard areaRatio >= 0.03 else { continue }
            let cx = (sumX[id] ?? 0) / Double(c)
            let cy = (sumY[id] ?? 0) / Double(c)
            // 优先选质心靠近裁剪中心且面积充足的实例
            let dist = hypot(cx - 0.5, cy - 0.5) - min(0.15, areaRatio * 0.35)
            if dist < bestScore {
                bestScore = dist
                bestId = id
            }
        }
        return bestId
    }
}
