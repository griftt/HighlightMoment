//
//  EnhancedReIDExtractor.swift
//  VideoAnalysisSDK
//
//  升级版多骨干 ReID 特征融合器：
//  在现有 OSNet（行人重识别专用，512 维）基础上，融合 Apple Vision 原生基础视觉模型
//  VNGenerateImageFeaturePrintRequest（macOS 14+ Revision 2，端侧神经引擎零增量体积），
//  显著增强对球鞋配色、袜子、发型、护具、纹理与体态等细粒度外观的区分度。
//
//  融合数学性质：
//    z = [sqrt(alpha) * normalize(osnet), sqrt(1 - alpha) * normalize(visionFP)]
//    ||z|| = 1，cos(z1, z2) = alpha * cos(osnet1, osnet2) + (1 - alpha) * cos(fp1, fp2)
//

import Foundation
import CoreGraphics
import Vision

internal enum EnhancedReIDExtractor {

    /// 提取 Apple Vision 基础视觉特征向量（并做 L2 归一化）
    static func extractVisionFeaturePrint(from cgImage: CGImage) -> [Float]? {
        let request = VNGenerateImageFeaturePrintRequest()
        if #available(macOS 14.0, iOS 17.0, *) {
            request.revision = VNGenerateImageFeaturePrintRequestRevision2
        }
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let obs = request.results?.first as? VNFeaturePrintObservation,
              obs.elementCount > 0 else {
            return nil
        }

        let count = obs.elementCount
        var values = [Float](repeating: 0, count: count)
        if obs.elementType == .float {
            obs.data.withUnsafeBytes { raw in
                guard let ptr = raw.bindMemory(to: Float.self).baseAddress else { return }
                for i in 0..<count { values[i] = ptr[i] }
            }
        } else if obs.elementType == .double {
            obs.data.withUnsafeBytes { raw in
                guard let ptr = raw.bindMemory(to: Double.self).baseAddress else { return }
                for i in 0..<count { values[i] = Float(ptr[i]) }
            }
        } else {
            return nil
        }

        return l2Normalize(values)
    }

    /// 块级加权拼接融合：保证融合后向量为单位向量，余弦相似度等于两路余弦相似度的加权平均
    /// - Parameters:
    ///   - osnet: OSNet 512 维特征（可为 nil）
    ///   - visionFP: Vision FeaturePrint / DINOv2 特征（可为 nil）
    ///   - osnetWeight: OSNet 权重（0...1），其余权重归视觉基座模型
    static func fuse(osnet: [Float]?, visionFP: [Float]?, osnetWeight: Float = 0.60) -> [Float]? {
        let normO = osnet.flatMap(l2Normalize)
        let normV = visionFP.flatMap(l2Normalize)

        if let o = normO, let v = normV {
            let alpha = min(max(osnetWeight, 0.0), 1.0)
            let wO = sqrt(alpha)
            let wV = sqrt(1.0 - alpha)
            var out = [Float]()
            out.reserveCapacity(o.count + v.count)
            for x in o { out.append(x * wO) }
            for x in v { out.append(x * wV) }
            return l2Normalize(out)
        }
        return normO ?? normV
    }

    /// 构造结构化双模态特征槽位，保留各路独立向量以防单路缺失造成维度不匹配归零
    static func makeModalityEmbedding(
        osnet: [Float]?,
        foundation: [Float]?,
        osnetWeight: Float = 0.60
    ) -> ModalityEmbedding? {
        let emb = ModalityEmbedding(osnet: osnet, foundation: foundation, osnetWeight: osnetWeight)
        return emb.isEmpty ? nil : emb
    }

    static func l2Normalize(_ vec: [Float]) -> [Float]? {
        guard !vec.isEmpty else { return nil }
        var sumSq: Float = 0
        for x in vec { sumSq += x * x }
        let norm = sqrt(sumSq)
        guard norm > 1e-6 else { return nil }
        let inv = 1.0 / norm
        return vec.map { $0 * inv }
    }
}
