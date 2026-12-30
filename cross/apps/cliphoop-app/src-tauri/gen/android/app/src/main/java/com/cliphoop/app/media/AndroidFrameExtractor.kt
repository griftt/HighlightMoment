package com.cliphoop.app.media

import android.graphics.Bitmap
import android.graphics.Matrix
import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.os.Build
import java.util.concurrent.atomic.AtomicBoolean

data class ExtractedRgbFrame(
    val index: Int,
    val timestampUs: Long,
    val width: Int,
    val height: Int,
    val rgbBytes: ByteArray,
    val usedHardwareCodec: Boolean,
)

/**
 * Clean inference sink interface reserved for cliphoop-core JNI / NNAPI / XNNPACK integration.
 * Returning false stops extraction immediately.
 */
fun interface FrameInferenceSink {
    fun onRgb720pFrame(frame: ExtractedRgbFrame): Boolean
}

data class FrameExtractionSummary(
    val extractedCount: Int,
    val width: Int,
    val height: Int,
    val usedHardwareCodec: Boolean,
    val cancelled: Boolean,
)

/**
 * Hardware MediaCodec 720p RGB frame extractor operating directly on SAF content:// ParcelFileDescriptors.
 * Decodes at target interval with optional 180° flip, feeding packed RGB_888 tensors to NNAPI/XNNPACK.
 */
class AndroidFrameExtractor(private val mediaStoreHelper: AndroidMediaStoreHelper) {

    fun extractRgb720pFrames(
        uriString: String,
        intervalMs: Long = 200L,
        maxFrames: Int = 16,
        rotate180: Boolean = false,
        cancelFlag: AtomicBoolean = AtomicBoolean(false),
        sink: FrameInferenceSink,
    ): FrameExtractionSummary {
        val safeIntervalUs = intervalMs.coerceAtLeast(16L) * 1000L
        val safeMax = maxFrames.coerceIn(1, 10_000)

        val hwResult = runCatching {
            decodeViaMediaCodec(uriString, safeIntervalUs, safeMax, rotate180, cancelFlag, sink)
        }.getOrNull()

        if (hwResult != null && hwResult.extractedCount > 0) {
            return hwResult
        }

        return decodeViaMetadataRetrieverFallback(
            uriString = uriString,
            intervalUs = safeIntervalUs,
            maxFrames = safeMax,
            rotate180 = rotate180,
            cancelFlag = cancelFlag,
            sink = sink,
        )
    }

    private fun decodeViaMediaCodec(
        uriString: String,
        intervalUs: Long,
        maxFrames: Int,
        rotate180: Boolean,
        cancelFlag: AtomicBoolean,
        sink: FrameInferenceSink,
    ): FrameExtractionSummary {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        var extracted = 0
        var outWidth = 1280
        var outHeight = 720

        mediaStoreHelper.openReadDescriptor(uriString).use { pfd ->
            try {
                extractor.setDataSource(pfd.fileDescriptor)
                var videoTrackIdx = -1
                var videoFormat: MediaFormat? = null
                for (i in 0 until extractor.trackCount) {
                    val fmt = extractor.getTrackFormat(i)
                    val mime = fmt.getString(MediaFormat.KEY_MIME) ?: continue
                    if (mime.startsWith("video/")) {
                        videoTrackIdx = i
                        videoFormat = fmt
                        break
                    }
                }
                if (videoTrackIdx < 0 || videoFormat == null) {
                    return FrameExtractionSummary(0, 0, 0, false, false)
                }

                extractor.selectTrack(videoTrackIdx)
                val mime = videoFormat.getString(MediaFormat.KEY_MIME)!!
                val srcW = videoFormat.getInteger(MediaFormat.KEY_WIDTH)
                val srcH = videoFormat.getInteger(MediaFormat.KEY_HEIGHT)
                val scaled = compute720pBounds(srcW, srcH)
                outWidth = scaled.first
                outHeight = scaled.second

                videoFormat.setInteger(
                    MediaFormat.KEY_COLOR_FORMAT,
                    MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible
                )
                codec = MediaCodec.createDecoderByType(mime).apply {
                    configure(videoFormat, null, null, 0)
                    start()
                }

                val activeCodec = codec!!
                val bufferInfo = MediaCodec.BufferInfo()
                var inputDone = false
                var nextTargetUs = 0L

                while (!cancelFlag.get() && extracted < maxFrames) {
                    if (!inputDone) {
                        val inIdx = activeCodec.dequeueInputBuffer(10_000)
                        if (inIdx >= 0) {
                            val inBuf = activeCodec.getInputBuffer(inIdx)
                            val sampleSize = if (inBuf != null) extractor.readSampleData(inBuf, 0) else -1
                            if (sampleSize < 0) {
                                activeCodec.queueInputBuffer(
                                    inIdx,
                                    0,
                                    0,
                                    0L,
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM
                                )
                                inputDone = true
                            } else {
                                activeCodec.queueInputBuffer(
                                    inIdx,
                                    0,
                                    sampleSize,
                                    extractor.sampleTime,
                                    0
                                )
                                extractor.advance()
                            }
                        }
                    }

                    val outIdx = activeCodec.dequeueOutputBuffer(bufferInfo, 10_000)
                    if (outIdx >= 0) {
                        val ptsUs = bufferInfo.presentationTimeUs
                        val shouldSample = ptsUs >= nextTargetUs && bufferInfo.size > 0
                        if (shouldSample) {
                            val image = activeCodec.getOutputImage(outIdx)
                            if (image != null) {
                                val rgb = yuvImageToScaledRgb(image, outWidth, outHeight, rotate180)
                                image.close()
                                val keepGoing = sink.onRgb720pFrame(
                                    ExtractedRgbFrame(
                                        index = extracted,
                                        timestampUs = ptsUs,
                                        width = outWidth,
                                        height = outHeight,
                                        rgbBytes = rgb,
                                        usedHardwareCodec = true,
                                    )
                                )
                                extracted += 1
                                nextTargetUs = ptsUs + intervalUs
                                if (!keepGoing) {
                                    activeCodec.releaseOutputBuffer(outIdx, false)
                                    break
                                }
                            }
                        }
                        activeCodec.releaseOutputBuffer(outIdx, false)
                        if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            break
                        }
                    }
                }
            } finally {
                runCatching { codec?.stop() }
                runCatching { codec?.release() }
                runCatching { extractor.release() }
            }
        }

        return FrameExtractionSummary(
            extractedCount = extracted,
            width = outWidth,
            height = outHeight,
            usedHardwareCodec = true,
            cancelled = cancelFlag.get(),
        )
    }

    private fun decodeViaMetadataRetrieverFallback(
        uriString: String,
        intervalUs: Long,
        maxFrames: Int,
        rotate180: Boolean,
        cancelFlag: AtomicBoolean,
        sink: FrameInferenceSink,
    ): FrameExtractionSummary {
        val retriever = MediaMetadataRetriever()
        var extracted = 0
        var outWidth = 1280
        var outHeight = 720

        mediaStoreHelper.openReadDescriptor(uriString).use { pfd ->
            try {
                retriever.setDataSource(pfd.fileDescriptor)
                val durationUs =
                    (retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                        ?.toLongOrNull() ?: 0L) * 1000L
                val srcW = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
                    ?.toIntOrNull() ?: 1280
                val srcH = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
                    ?.toIntOrNull() ?: 720
                val scaled = compute720pBounds(srcW, srcH)
                outWidth = scaled.first
                outHeight = scaled.second

                var tsUs = 0L
                while (!cancelFlag.get() && extracted < maxFrames && (durationUs == 0L || tsUs <= durationUs)) {
                    val bmp = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                        retriever.getScaledFrameAtTime(
                            tsUs,
                            MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                            outWidth,
                            outHeight
                        )
                    } else {
                        retriever.getFrameAtTime(tsUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    }
                    if (bmp != null) {
                        val prepared = prepareBitmap(bmp, outWidth, outHeight, rotate180)
                        val rgb = bitmapToRgbBytes(prepared)
                        if (prepared !== bmp) prepared.recycle()
                        bmp.recycle()

                        val keepGoing = sink.onRgb720pFrame(
                            ExtractedRgbFrame(
                                index = extracted,
                                timestampUs = tsUs,
                                width = outWidth,
                                height = outHeight,
                                rgbBytes = rgb,
                                usedHardwareCodec = false,
                            )
                        )
                        extracted += 1
                        if (!keepGoing) break
                    }
                    tsUs += intervalUs
                }
            } finally {
                runCatching { retriever.release() }
            }
        }

        return FrameExtractionSummary(
            extractedCount = extracted,
            width = outWidth,
            height = outHeight,
            usedHardwareCodec = false,
            cancelled = cancelFlag.get(),
        )
    }

    private fun compute720pBounds(srcW: Int, srcH: Int): Pair<Int, Int> {
        val safeW = srcW.coerceAtLeast(16)
        val safeH = srcH.coerceAtLeast(16)
        val scale = minOf(1280.0 / safeW, 720.0 / safeH, 1.0)
        val w = ((safeW * scale).toInt() and 1.inv()).coerceAtLeast(2)
        val h = ((safeH * scale).toInt() and 1.inv()).coerceAtLeast(2)
        return w to h
    }

    private fun prepareBitmap(src: Bitmap, targetW: Int, targetH: Int, rotate180: Boolean): Bitmap {
        if (!rotate180 && src.width == targetW && src.height == targetH) {
            return src
        }
        val matrix = Matrix().apply {
            postScale(targetW.toFloat() / src.width, targetH.toFloat() / src.height)
            if (rotate180) {
                postRotate(180f, targetW / 2f, targetH / 2f)
            }
        }
        return Bitmap.createBitmap(src, 0, 0, src.width, src.height, matrix, true)
    }

    private fun bitmapToRgbBytes(bmp: Bitmap): ByteArray {
        val w = bmp.width
        val h = bmp.height
        val pixels = IntArray(w * h)
        bmp.getPixels(pixels, 0, w, 0, 0, w, h)
        val rgb = ByteArray(w * h * 3)
        var offset = 0
        for (px in pixels) {
            rgb[offset++] = ((px shr 16) and 0xFF).toByte()
            rgb[offset++] = ((px shr 8) and 0xFF).toByte()
            rgb[offset++] = (px and 0xFF).toByte()
        }
        return rgb
    }

    private fun yuvImageToScaledRgb(
        image: Image,
        outW: Int,
        outH: Int,
        rotate180: Boolean,
    ): ByteArray {
        val srcW = image.width
        val srcH = image.height
        val yPlane = image.planes[0]
        val uPlane = image.planes[1]
        val vPlane = image.planes[2]

        val yBuf = yPlane.buffer
        val uBuf = uPlane.buffer
        val vBuf = vPlane.buffer

        val yRowStride = yPlane.rowStride
        val yPixelStride = yPlane.pixelStride
        val uvRowStride = uPlane.rowStride
        val uvPixelStride = uPlane.pixelStride

        val out = ByteArray(outW * outH * 3)
        var dst = 0

        for (dy in 0 until outH) {
            val syRaw = (dy * srcH) / outH
            val sy = if (rotate180) (srcH - 1 - syRaw) else syRaw
            val uvRow = (sy shr 1) * uvRowStride
            val yRow = sy * yRowStride

            for (dx in 0 until outW) {
                val sxRaw = (dx * srcW) / outW
                val sx = if (rotate180) (srcW - 1 - sxRaw) else sxRaw

                val yVal = (yBuf.get(yRow + sx * yPixelStride).toInt() and 0xFF)
                val uvIdx = uvRow + (sx shr 1) * uvPixelStride
                val uVal = (uBuf.get(uvIdx).toInt() and 0xFF) - 128
                val vVal = (vBuf.get(uvIdx).toInt() and 0xFF) - 128

                val r = (yVal + 1.370705f * vVal).toInt().coerceIn(0, 255)
                val g = (yVal - 0.337633f * uVal - 0.698001f * vVal).toInt().coerceIn(0, 255)
                val b = (yVal + 1.732446f * uVal).toInt().coerceIn(0, 255)

                out[dst++] = r.toByte()
                out[dst++] = g.toByte()
                out[dst++] = b.toByte()
            }
        }
        return out
    }
}
