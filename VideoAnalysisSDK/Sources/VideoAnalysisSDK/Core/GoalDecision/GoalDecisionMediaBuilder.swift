//
//  GoalDecisionMediaBuilder.swift
//  VideoAnalysisSDK
//
//  纯原生 AVFoundation 送审素材构建器（支持 iOS + macOS，零外部依赖）
//  • 远景小篮筐 (rim.width < 0.06)：720×720 正方形 ROI + 3.5s + 2.0× 慢放无声 MP4
//  • 近景大篮筐 (rim.width >= 0.06)：1080p 原画幅 + 4.0s + 1.5× 慢放无声 MP4
//  • 仅支持图像的 VLM 策略：同窗口 + 同 ROI 自动抽 6 帧拼 3×2 分镜 JPEG 或帧序列
//

import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum GoalDecisionMediaBuilder {
    public static let roiRimWidthScale: CGFloat = 9.0
    public static let roiMinSideRatio: CGFloat = 0.45
    /// 动态机位远景 ROI 参数：略宽于固定机位，为手持晃动/跟拍微移留余量
    public static let dynamicRoiRimWidthScale: CGFloat = 12.0
    public static let dynamicRoiMinSideRatio: CGFloat = 0.55
    public static let roiYShiftRatio: CGFloat = 0.08
    public static let roiOutputSize: Int = 720
    public static let fullMaxHeight: Int = 1080

    public static let fullStartOffset: TimeInterval = 1.0
    public static let fullReviewDuration: TimeInterval = 4.0
    public static let fullSlowFactor: Double = 1.5

    public static let roiStartOffset: TimeInterval = 1.5
    public static let roiReviewDuration: TimeInterval = 3.5
    public static let roiSlowFactor: Double = 2.0

    public static func shouldUseRimROI(
        rimBox: CGRect,
        frameWidth: Int,
        frameHeight: Int,
        threshold: CGFloat = 0.06
    ) -> Bool {
        guard frameWidth > 0, frameHeight > 0 else { return false }
        return rimBox.width > 0 && rimBox.width < threshold
    }

    /// 计算对齐左上角显示坐标系的偶数边长正方形 ROI 裁剪框
    public static func computeRimROICrop(
        rimBox: CGRect,
        frameWidth: Int,
        frameHeight: Int,
        roiScale: CGFloat = roiRimWidthScale,
        minSideRatio: CGFloat = roiMinSideRatio
    ) -> CGRect {
        let shortSide = min(frameWidth, frameHeight)
        let minSide = min(shortSide, max(2, Int((minSideRatio * CGFloat(shortSide)).rounded())))
        let desired = Int((roiScale * rimBox.width * CGFloat(frameWidth)).rounded())
        var side = max(minSide, min(shortSide, desired))
        side = max(2, side - (side % 2))

        let cx = rimBox.midX * CGFloat(frameWidth)
        let cy = rimBox.midY * CGFloat(frameHeight)
        let x0 = max(0, min(frameWidth - side, Int((cx - CGFloat(side) / 2.0).rounded())))
        let y0 = max(
            0,
            min(frameHeight - side, Int((cy - CGFloat(side) * (0.5 - roiYShiftRatio)).rounded()))
        )
        return CGRect(x: x0, y: y0, width: side, height: side)
    }

    /// 计算送审时间窗口（源视频中的 start 与 length）
    public static func reviewWindow(
        timestamp: TimeInterval,
        videoDuration: TimeInterval,
        pre: TimeInterval,
        post: TimeInterval,
        useROI: Bool
    ) -> (start: TimeInterval, length: TimeInterval) {
        let clipStart = max(0.0, timestamp - pre)
        let clipEnd = min(videoDuration, timestamp + post)
        let offset = useROI ? roiStartOffset : fullStartOffset
        let targetDuration = useROI ? roiReviewDuration : fullReviewDuration
        let start = min(clipEnd, clipStart + offset)
        let length = min(targetDuration, max(0.0, clipEnd - start))
        return (start, length)
    }

    /// 按策略声明的 preferredMedia 构建送审素材
    public static func buildMedia(
        asset: AVAsset,
        candidate: GoalCandidate,
        rimBox: CGRect,
        rotate180: Bool,
        config: GoalDecisionConfig,
        preferredMedia: GoalDecisionMediaKind,
        workDirectory: URL,
        forceFullFrame: Bool = false,
        isDynamicCamera: Bool = false
    ) async throws -> (media: GoalDecisionMedia, reviewMode: GoalDecisionReviewMode) {
        guard let videoTrack = asset.tracks(withMediaType: .video).first else {
            throw VideoAnalysisError.readerCreationFailed(
                VideoAnalysisLocalization.string("video_analysis.error.video_track_not_found", default: "Video track not found")
            )
        }
        let orientedSize = displaySize(for: videoTrack)
        let frameW = max(2, Int(orientedSize.width.rounded()))
        let frameH = max(2, Int(orientedSize.height.rounded()))
        let useROI = !forceFullFrame && shouldUseRimROI(
            rimBox: rimBox,
            frameWidth: frameW,
            frameHeight: frameH,
            threshold: config.farRimWidthThreshold
        )
        let reviewMode: GoalDecisionReviewMode = useROI ? .roi2x : .full1_5x
        let videoDuration = asset.duration.seconds
        let window = reviewWindow(
            timestamp: candidate.timestamp,
            videoDuration: videoDuration,
            pre: config.preSeconds,
            post: config.postSeconds,
            useROI: useROI
        )
        guard window.length > 0.05 else {
            throw VideoAnalysisError.invalidTimeRange
        }
        let cropRect: CGRect?
        if useROI {
            cropRect = computeRimROICrop(
                rimBox: rimBox,
                frameWidth: frameW,
                frameHeight: frameH,
                roiScale: isDynamicCamera ? dynamicRoiRimWidthScale : roiRimWidthScale,
                minSideRatio: isDynamicCamera ? dynamicRoiMinSideRatio : roiMinSideRatio
            )
        } else {
            cropRect = nil
        }

        switch preferredMedia {
        case .videoClip:
            let suffix = useROI ? "review_roi" : "review"
            let filename = String(format: "cand_%03d_%.2fs_%@.mp4", candidate.index, candidate.timestamp, suffix)
            let outputURL = workDirectory.appendingPathComponent(filename)
            let slowFactor = useROI ? roiSlowFactor : fullSlowFactor
            try await exportSilentSlowVideo(
                asset: asset,
                videoTrack: videoTrack,
                start: window.start,
                duration: window.length,
                slowFactor: slowFactor,
                rotate180: rotate180,
                cropRect: cropRect,
                displaySize: CGSize(width: frameW, height: frameH),
                outputURL: outputURL
            )
            return (.videoClip(url: outputURL), reviewMode)

        case .keyframeGrid:
            let frames = extractFrames(
                asset: asset,
                start: window.start,
                duration: window.length,
                count: 6,
                rotate180: rotate180,
                cropRect: cropRect
            )
            guard !frames.isEmpty, let jpeg = encodeGridJPEG(frames: frames, columns: 3, rows: 2) else {
                throw VideoAnalysisError.exportFailed(
                    VideoAnalysisLocalization.string("goal_decision.error.keyframe_grid_failed", default: "Failed to generate keyframe grid")
                )
            }
            return (.keyframeGrid(data: jpeg, frameCount: frames.count), reviewMode)

        case .keyframeSequence:
            let frames = extractFrames(
                asset: asset,
                start: window.start,
                duration: window.length,
                count: 6,
                rotate180: rotate180,
                cropRect: cropRect
            )
            let jpegs = frames.compactMap { encodeJPEG(image: $0, quality: 0.82) }
            guard !jpegs.isEmpty else {
                throw VideoAnalysisError.exportFailed(
                    VideoAnalysisLocalization.string("goal_decision.error.keyframe_sequence_failed", default: "Failed to generate keyframe sequence")
                )
            }
            return (.keyframeSequence(frames: jpegs), reviewMode)
        }
    }

    // MARK: - Native AVFoundation Silent Slow-Motion Export

    private static func exportSilentSlowVideo(
        asset: AVAsset,
        videoTrack: AVAssetTrack,
        start: TimeInterval,
        duration: TimeInterval,
        slowFactor: Double,
        rotate180: Bool,
        cropRect: CGRect?,
        displaySize: CGSize,
        outputURL: URL
    ) async throws {
        if FileManager.default.fileExists(atPath: outputURL.path),
           let attrs = try? FileManager.default.attributesOfItem(atPath: outputURL.path),
           let size = attrs[.size] as? NSNumber, size.int64Value > 0 {
            return
        }
        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let composition = AVMutableComposition()
        guard let compTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw VideoAnalysisError.exportFailed(
                VideoAnalysisLocalization.string("goal_decision.error.composition_track_failed", default: "Failed to create composition video track")
            )
        }

        let sourceRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 600),
            duration: CMTime(seconds: duration, preferredTimescale: 600)
        )
        try compTrack.insertTimeRange(sourceRange, of: videoTrack, at: .zero)

        let insertedRange = CMTimeRange(start: .zero, duration: compTrack.timeRange.duration)
        let scaledDuration = CMTime(
            seconds: compTrack.timeRange.duration.seconds * slowFactor,
            preferredTimescale: 600
        )
        compTrack.scaleTimeRange(insertedRange, toDuration: scaledDuration)

        // 计算目标输出尺寸与变换（将源视频摆正 -> 可选 180° -> 裁剪 -> 缩放）
        let baseTransform = normalizedDisplayTransform(for: videoTrack, displaySize: displaySize, rotate180: rotate180)
        let renderSize: CGSize
        let finalTransform: CGAffineTransform
        if let crop = cropRect {
            renderSize = CGSize(width: roiOutputSize, height: roiOutputSize)
            let scaleX = renderSize.width / crop.width
            let scaleY = renderSize.height / crop.height
            finalTransform = baseTransform
                .concatenating(CGAffineTransform(translationX: -crop.origin.x, y: -crop.origin.y))
                .concatenating(CGAffineTransform(scaleX: scaleX, y: scaleY))
        } else {
            let scale = min(1.0, CGFloat(fullMaxHeight) / max(1.0, displaySize.height))
            var outW = max(2, Int((displaySize.width * scale).rounded()))
            var outH = max(2, Int((displaySize.height * scale).rounded()))
            outW -= outW % 2
            outH -= outH % 2
            renderSize = CGSize(width: outW, height: outH)
            let sx = renderSize.width / max(1.0, displaySize.width)
            let sy = renderSize.height / max(1.0, displaySize.height)
            finalTransform = baseTransform.concatenating(CGAffineTransform(scaleX: sx, y: sy))
        }

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        let nominalFPS = max(15.0, min(60.0, Double(videoTrack.nominalFrameRate)))
        let outFPS = max(15, min(30, Int((nominalFPS / slowFactor).rounded())))
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(outFPS))

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: scaledDuration)
        let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: compTrack)
        layerInstruction.setTransform(finalTransform, at: .zero)
        instruction.layerInstructions = [layerInstruction]
        videoComposition.instructions = [instruction]

        let tmpURL = outputURL.deletingLastPathComponent()
            .appendingPathComponent("\(outputURL.deletingPathExtension().lastPathComponent).\(UUID().uuidString.prefix(8)).part.mp4")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        // 使用 AVAssetReaderVideoCompositionOutput + AVAssetWriter 控制 H.264 码率：
        // 相比 AVAssetExportPresetHighestQuality（单条 2–4.5 MB），将送审片压到 ~350–700 KB，
        // 既保持 720×720 / 1080p 清晰度，又避免 Base64 并发上传拖慢或断连。
        let targetBitRate = (cropRect != nil) ? 450_000 : 900_000
        try await transcodeComposition(
            composition: composition,
            compTrack: compTrack,
            videoComposition: videoComposition,
            renderSize: renderSize,
            outFPS: outFPS,
            bitRate: targetBitRate,
            outputURL: tmpURL
        )

        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }
        try FileManager.default.moveItem(at: tmpURL, to: outputURL)
    }

    private static func transcodeComposition(
        composition: AVMutableComposition,
        compTrack: AVMutableCompositionTrack,
        videoComposition: AVMutableVideoComposition,
        renderSize: CGSize,
        outFPS: Int,
        bitRate: Int,
        outputURL: URL
    ) async throws {
        let reader = try AVAssetReader(asset: composition)
        let readerOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: [compTrack],
            videoSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            ]
        )
        readerOutput.videoComposition = videoComposition
        readerOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(readerOutput) else {
            throw VideoAnalysisError.exportFailed("Unable to add AVAssetReaderVideoCompositionOutput")
        }
        reader.add(readerOutput)

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: max(2, Int(renderSize.width.rounded()) & ~1),
            AVVideoHeightKey: max(2, Int(renderSize.height.rounded()) & ~1),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264MainAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: max(15, outFPS * 2),
                AVVideoExpectedSourceFrameRateKey: outFPS,
            ],
        ]
        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        writerInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(writerInput) else {
            throw VideoAnalysisError.exportFailed("Unable to add AVAssetWriterInput")
        }
        writer.add(writerInput)

        guard reader.startReading() else {
            throw VideoAnalysisError.exportFailed(reader.error?.localizedDescription ?? "Unable to start reading review video")
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw VideoAnalysisError.exportFailed(writer.error?.localizedDescription ?? "Unable to start writing review video")
        }
        writer.startSession(atSourceTime: .zero)

        let queue = DispatchQueue(label: "com.highlightmoment.decision.transcode", qos: .userInitiated)
        let stateLock = NSLock()
        var resumed = false
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let finish: @Sendable (Result<Void, Error>) -> Void = { result in
                stateLock.lock()
                let shouldResume = !resumed
                resumed = true
                stateLock.unlock()
                guard shouldResume else { return }
                continuation.resume(with: result)
            }

            writerInput.requestMediaDataWhenReady(on: queue) {
                while writerInput.isReadyForMoreMediaData {
                    if let sampleBuffer = readerOutput.copyNextSampleBuffer() {
                        if !writerInput.append(sampleBuffer) {
                            reader.cancelReading()
                            writerInput.markAsFinished()
                            let err = writer.error ?? VideoAnalysisError.exportFailed("Failed to write review video frame")
                            writer.cancelWriting()
                            finish(.failure(err))
                            return
                        }
                    } else {
                        writerInput.markAsFinished()
                        if reader.status == .failed {
                            let err = reader.error ?? VideoAnalysisError.exportFailed("Failed to read review video frame")
                            writer.cancelWriting()
                            finish(.failure(err))
                            return
                        }
                        writer.finishWriting {
                            if writer.status == .completed {
                                finish(.success(()))
                            } else {
                                let err = writer.error ?? VideoAnalysisError.exportFailed("Failed to finalize review video (status=\(writer.status.rawValue))")
                                finish(.failure(err))
                            }
                        }
                        return
                    }
                }
            }
        }
    }

    private static func displaySize(for track: AVAssetTrack) -> CGSize {
        let rect = CGRect(origin: .zero, size: track.naturalSize).applying(track.preferredTransform)
        return CGSize(width: abs(rect.width), height: abs(rect.height))
    }

    private static func normalizedDisplayTransform(
        for track: AVAssetTrack,
        displaySize: CGSize,
        rotate180: Bool
    ) -> CGAffineTransform {
        let naturalRect = CGRect(origin: .zero, size: track.naturalSize)
        let transformedRect = naturalRect.applying(track.preferredTransform)
        var t = track.preferredTransform.concatenating(
            CGAffineTransform(translationX: -transformedRect.origin.x, y: -transformedRect.origin.y)
        )
        if rotate180 {
            t = t.concatenating(
                CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: displaySize.width, ty: displaySize.height)
            )
        }
        return t
    }

    // MARK: - Keyframe Grid / Sequence Extraction

    private static func extractFrames(
        asset: AVAsset,
        start: TimeInterval,
        duration: TimeInterval,
        count: Int,
        rotate180: Bool,
        cropRect: CGRect?
    ) -> [CGImage] {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)

        var images: [CGImage] = []
        let n = max(1, count)
        for idx in 0..<n {
            let frac = n == 1 ? 0.5 : Double(idx) / Double(n - 1)
            let ts = start + duration * frac
            let time = CMTime(seconds: ts, preferredTimescale: 600)
            guard var cg = try? generator.copyCGImage(at: time, actualTime: nil) else { continue }
            if rotate180, let flipped = rotateImage180(cg) {
                cg = flipped
            }
            if let crop = cropRect {
                let bounded = crop.intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
                if !bounded.isEmpty, let cropped = cg.cropping(to: bounded) {
                    cg = cropped
                }
            }
            images.append(cg)
        }
        return images
    }

    private static func rotateImage180(_ image: CGImage) -> CGImage? {
        let w = image.width
        let h = image.height
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.translateBy(x: CGFloat(w), y: CGFloat(h))
        ctx.rotate(by: .pi)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    private static func encodeGridJPEG(frames: [CGImage], columns: Int, rows: Int) -> Data? {
        let cellW = 360
        let cellH = 360
        let totalW = cellW * columns
        let totalH = cellH * rows
        guard let ctx = CGContext(
            data: nil,
            width: totalW,
            height: totalH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: totalW, height: totalH))

        for (idx, frame) in frames.prefix(columns * rows).enumerated() {
            let col = idx % columns
            let row = idx / columns
            // CGContext 原点在左下角，row 0 绘制在顶部
            let x = col * cellW
            let y = (rows - 1 - row) * cellH
            ctx.draw(frame, in: CGRect(x: x, y: y, width: cellW, height: cellH))
        }
        guard let stitched = ctx.makeImage() else { return nil }
        return encodeJPEG(image: stitched, quality: 0.85)
    }

    private static func encodeJPEG(image: CGImage, quality: CGFloat) -> Data? {
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            mutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else { return nil }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutableData as Data
    }
}
