//
//  ShooterGroupingMaskRetryTests.swift
//  VideoAnalysisSDKTests
//
//  P0：狭长裁剪图 Mask 失败后在方形中性灰画布重试，并把 maskedImage / maskBuffer 裁回原裁剪坐标系；
//  P1：主帧（avatar 帧）Mask 存在多实例（maskInstanceCount > 1）时仅置 needsReview，不改变聚类 groupId。
//

import XCTest
import CoreGraphics
import CoreVideo
@testable import VideoAnalysisSDK

final class ShooterGroupingMaskRetryTests: XCTestCase {

    // MARK: - Helpers

    private func makeImage(
        width: Int,
        height: Int,
        pixel: (Int, Int) -> (r: UInt8, g: UInt8, b: UInt8)
    ) -> CGImage {
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let color = pixel(x, y)
                let off = (y * width + x) * 4
                rgba[off] = color.r
                rgba[off + 1] = color.g
                rgba[off + 2] = color.b
                rgba[off + 3] = 255
            }
        }
        let ctx = CGContext(
            data: &rgba,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return ctx.makeImage()!
    }

    private func readPixel(_ image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
        var rgba = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ctx = CGContext(
            data: &rgba,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let off = (y * image.width + x) * 4
        return (rgba[off], rgba[off + 1], rgba[off + 2])
    }

    private func makeMaskBuffer(
        width: Int,
        height: Int,
        value: (Int, Int) -> UInt8
    ) -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_OneComponent8,
            nil,
            &pb
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        let buffer = pb!
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let bpr = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            let row = base.advanced(by: y * bpr)
            for x in 0..<width {
                row[x] = value(x, y)
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    private func maskValue(_ buffer: CVPixelBuffer, x: Int, y: Int) -> UInt8 {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let bpr = CVPixelBufferGetBytesPerRow(buffer)
        return base[y * bpr + x]
    }

    // MARK: - P0: 方形画布 / 回裁坐标映射

    func testSquarePaddingLayoutCentersNarrowAndWideCrops() {
        // 失败样本典型窄高裁剪：47 x 161
        let narrow = PersonMaskHelper.squarePaddingLayout(width: 47, height: 161)
        XCTAssertEqual(narrow?.side, 161)
        XCTAssertEqual(narrow?.cropBounds, CGRect(x: 57, y: 0, width: 47, height: 161))

        // 宽矮裁剪：160 x 50，水平居中、垂直留灰边
        let wide = PersonMaskHelper.squarePaddingLayout(width: 160, height: 50)
        XCTAssertEqual(wide?.side, 160)
        XCTAssertEqual(wide?.cropBounds, CGRect(x: 0, y: 55, width: 160, height: 50))

        XCTAssertNil(PersonMaskHelper.squarePaddingLayout(width: 0, height: 10))
        XCTAssertNil(PersonMaskHelper.squarePaddingLayout(width: 10, height: 0))
    }

    func testNormalizedCropRectForPaddedSquare() {
        let layout = PersonMaskHelper.squarePaddingLayout(width: 47, height: 161)!
        let norm = PersonMaskHelper.normalizedCropRect(
            cropBounds: layout.cropBounds,
            imageWidth: layout.side,
            imageHeight: layout.side
        )
        XCTAssertNotNil(norm)
        XCTAssertEqual(norm!.minX, 57.0 / 161.0, accuracy: 1e-9)
        XCTAssertEqual(norm!.minY, 0.0, accuracy: 1e-9)
        XCTAssertEqual(norm!.width, 47.0 / 161.0, accuracy: 1e-9)
        XCTAssertEqual(norm!.height, 1.0, accuracy: 1e-9)
        XCTAssertNil(PersonMaskHelper.normalizedCropRect(
            cropBounds: CGRect(x: 0, y: 0, width: 10, height: 10),
            imageWidth: 0,
            imageHeight: 10
        ))
    }

    func testPaddedSquareCanvasPlacesOriginalCropAndUncropRestoresPixels() {
        // 4x8 原图：上半红、下半蓝；画布扩成 8x8
        let src = makeImage(width: 4, height: 8) { _, y in
            y < 4 ? (255, 0, 0) : (0, 0, 255)
        }
        let padded = PersonMaskHelper.makePaddedSquareCanvas(from: src)
        XCTAssertNotNil(padded)
        XCTAssertEqual(padded!.image.width, 8)
        XCTAssertEqual(padded!.image.height, 8)
        XCTAssertEqual(padded!.cropBounds, CGRect(x: 2, y: 0, width: 4, height: 8))

        // 左侧 2 列是中性灰画布；原始内容顶/底方向与 y 偏移完全一致
        let border = readPixel(padded!.image, x: 0, y: 4)
        XCTAssertEqual(border.r, border.g, accuracy: 1)
        XCTAssertEqual(border.g, border.b, accuracy: 1)
        XCTAssertGreaterThan(border.r, 90, "画布应填充中性灰而非黑/白")
        XCTAssertLessThan(border.r, 190)

        let topLeft = readPixel(padded!.image, x: 2, y: 0)
        XCTAssertEqual(topLeft.r, 255)
        XCTAssertEqual(topLeft.b, 0)
        let bottomRight = readPixel(padded!.image, x: 5, y: 7)
        XCTAssertEqual(bottomRight.r, 0)
        XCTAssertEqual(bottomRight.b, 255)

        // 用同一 cropBounds 回裁后，尺寸与原图一致且上下未颠倒
        let restored = padded!.image.cropping(to: padded!.cropBounds)!
        XCTAssertEqual(restored.width, 4)
        XCTAssertEqual(restored.height, 8)
        let restoredTop = readPixel(restored, x: 0, y: 0)
        XCTAssertEqual(restoredTop.r, 255)
        XCTAssertEqual(restoredTop.b, 0)
        let restoredBottom = readPixel(restored, x: 3, y: 7)
        XCTAssertEqual(restoredBottom.r, 0)
        XCTAssertEqual(restoredBottom.b, 255)

        // 宽矮图（带垂直 padding）验证 CGContext 坐标翻转后左上角位置正确
        let wideSrc = makeImage(width: 8, height: 4) { _, y in
            y < 2 ? (255, 0, 0) : (0, 0, 255)
        }
        let widePadded = PersonMaskHelper.makePaddedSquareCanvas(from: wideSrc)!
        XCTAssertEqual(widePadded.cropBounds, CGRect(x: 0, y: 2, width: 8, height: 4))
        let wideTopBorder = readPixel(widePadded.image, x: 4, y: 0)
        XCTAssertEqual(wideTopBorder.r, wideTopBorder.g, accuracy: 1)
        XCTAssertEqual(wideTopBorder.g, wideTopBorder.b, accuracy: 1)
        XCTAssertGreaterThan(wideTopBorder.r, 90)
        XCTAssertLessThan(wideTopBorder.r, 190)
        let wideContentTop = readPixel(widePadded.image, x: 4, y: 2)
        XCTAssertEqual(wideContentTop.r, 255)
        let wideContentBottom = readPixel(widePadded.image, x: 4, y: 5)
        XCTAssertEqual(wideContentBottom.b, 255)
    }

    // MARK: - P0: maskBuffer 回裁坐标逐像素对齐

    func testCropMaskBufferMapsNormalizedBoundsExactlyWithoutInterpolation() {
        // 原始 Vision 原始 mask 分辨率可与输入尺寸不同；用唯一值 (y*20+x+1) 校验每个输出像素的最近邻映射
        let sourceWidth = 20
        let sourceHeight = 10
        let source = makeMaskBuffer(width: sourceWidth, height: sourceHeight) { x, y in
            UInt8(y * sourceWidth + x + 1)
        }
        let normalized = CGRect(x: 0.25, y: 0.2, width: 0.5, height: 0.6)
        let outputWidth = 10
        let outputHeight = 6
        let cropped = PersonMaskHelper.cropMaskBuffer(
            source,
            toNormalizedRect: normalized,
            outputWidth: outputWidth,
            outputHeight: outputHeight
        )
        XCTAssertNotNil(cropped)
        XCTAssertEqual(CVPixelBufferGetWidth(cropped!), outputWidth)
        XCTAssertEqual(CVPixelBufferGetHeight(cropped!), outputHeight)

        for y in 0..<outputHeight {
            let v = (Double(y) + 0.5) / Double(outputHeight)
            let srcY = min(sourceHeight - 1, max(0, Int(floor((normalized.minY + CGFloat(v) * normalized.height) * CGFloat(sourceHeight)))))
            for x in 0..<outputWidth {
                let u = (Double(x) + 0.5) / Double(outputWidth)
                let srcX = min(sourceWidth - 1, max(0, Int(floor((normalized.minX + CGFloat(u) * normalized.width) * CGFloat(sourceWidth)))))
                let expected = UInt8(srcY * sourceWidth + srcX + 1)
                XCTAssertEqual(
                    maskValue(cropped!, x: x, y: y),
                    expected,
                    "mask cropped pixel (\(x),\(y)) must map to exact source instance ID without interpolation"
                )
            }
        }

        let outside = PersonMaskHelper.cropMaskBuffer(
            source,
            toNormalizedRect: CGRect(x: 2.0, y: 2.0, width: 0.1, height: 0.1),
            outputWidth: 10,
            outputHeight: 6
        )
        XCTAssertNil(outside)
    }

    func testUncroppedPaddedMaskAlignsWithTorsoColorSampling() {
        // 原裁剪图 12x30：白色背景 + 中间蓝色球衣（x 4..<8, y 6..<24）
        let cropWidth = 12
        let cropHeight = 30
        let crop = makeImage(width: cropWidth, height: cropHeight) { x, y in
            (x >= 4 && x < 8 && y >= 6 && y < 24) ? (25, 65, 190) : (255, 255, 255)
        }
        // 模拟方形画布（side=30）下 Vision 返回的原始 mask：实例 1 仅在蓝色前景对应的 padded 区域
        let side = 30
        let xOffset = (side - cropWidth) / 2 // 9
        let paddedMask = makeMaskBuffer(width: side, height: side) { x, y in
            let paddedX = x - xOffset
            return (paddedX >= 4 && paddedX < 8 && y >= 6 && y < 24) ? 1 : 0
        }
        let layout = PersonMaskHelper.squarePaddingLayout(width: cropWidth, height: cropHeight)!
        let normalized = PersonMaskHelper.normalizedCropRect(
            cropBounds: layout.cropBounds,
            imageWidth: layout.side,
            imageHeight: layout.side
        )!
        let croppedMask = PersonMaskHelper.cropMaskBuffer(
            paddedMask,
            toNormalizedRect: normalized,
            outputWidth: cropWidth,
            outputHeight: cropHeight
        )!
        XCTAssertEqual(CVPixelBufferGetWidth(croppedMask), cropWidth)
        XCTAssertEqual(CVPixelBufferGetHeight(croppedMask), cropHeight)

        // 躯干窗口包含大量白色背景；只应采到与原裁剪图像素严格对齐的蓝色前景
        let sample = PersonMaskHelper.sampleMaskedTorsoColor(
            croppedImage: crop,
            maskBuffer: croppedMask,
            instanceId: 1,
            normalizedTorsoRect: CGRect(x: 0.20, y: 0.20, width: 0.60, height: 0.40)
        )
        XCTAssertNotNil(sample)
        XCTAssertLessThan(sample!.r, 0.20, "不应采到白色背景")
        XCTAssertLessThan(sample!.g, 0.35)
        XCTAssertGreaterThan(sample!.b, 0.65, "应精准采到蓝色球衣")
    }

    // MARK: - P1: 多实例 Mask 仅置 needsReview，不触发单实例误报

    private func makeDraft(
        needsReview: Bool,
        primaryMaskInstanceCount: Int,
        multiInstanceMaskFrameCount: Int = 0,
        keptMaskFrameCount: Int = 0,
        maskRetryUsed: Bool = false
    ) -> ShooterGroupingService.Stage1ClipDraft {
        ShooterGroupingService.Stage1ClipDraft(
            clipId: "clip",
            needsReview: needsReview,
            shotTimestamp: 1.0,
            bestOverlap: 0.05,
            avatarJPEG: nil,
            shooterStandingBoxes: [],
            shooterSkeletonRatios: [],
            shooterJerseyColors: [],
            sceneHeightSamples: [],
            preparedFrames: [],
            osnetOnlyFallbackCrop: nil,
            preparedFrameWeights: [],
            primaryMaskInstanceCount: primaryMaskInstanceCount,
            multiInstanceMaskFrameCount: multiInstanceMaskFrameCount,
            keptMaskFrameCount: keptMaskFrameCount,
            maskRetryUsed: maskRetryUsed
        )
    }

    func testStage1DraftRequiresReviewForPrimaryMultiInstanceButNotNoisyOrSingleInstance() {
        // 主帧（avatar 帧）多实例：触发复核
        let primaryMulti = makeDraft(
            needsReview: false,
            primaryMaskInstanceCount: 2,
            multiInstanceMaskFrameCount: 1,
            keptMaskFrameCount: 1
        )
        XCTAssertTrue(primaryMulti.requiresReview, "主帧 maskInstanceCount > 1 应标记 needsReview")

        // 单个非主帧噪声多实例（1/5）：不触发复核
        let noisyNonPrimary = makeDraft(
            needsReview: false,
            primaryMaskInstanceCount: 1,
            multiInstanceMaskFrameCount: 1,
            keptMaskFrameCount: 5
        )
        XCTAssertFalse(noisyNonPrimary.requiresReview, "仅个别非主帧多实例不应触发 needsReview")

        // 单实例即使走了 pad-square 重试也不应触发 needsReview
        let singleRetry = makeDraft(
            needsReview: false,
            primaryMaskInstanceCount: 1,
            multiInstanceMaskFrameCount: 0,
            keptMaskFrameCount: 5,
            maskRetryUsed: true
        )
        XCTAssertFalse(singleRetry.requiresReview, "单实例 Mask 不应被多实例规则误标待确认")
        XCTAssertTrue(singleRetry.maskRetryUsed)

        let clean = makeDraft(needsReview: false, primaryMaskInstanceCount: 0)
        XCTAssertFalse(clean.requiresReview)

        let baseReview = makeDraft(needsReview: true, primaryMaskInstanceCount: 1)
        XCTAssertTrue(baseReview.requiresReview)
    }
}
