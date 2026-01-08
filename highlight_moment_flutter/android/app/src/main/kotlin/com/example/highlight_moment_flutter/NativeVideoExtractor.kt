package com.example.highlight_moment_flutter

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.media.ThumbnailUtils
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import kotlinx.coroutines.*
import java.io.ByteArrayOutputStream
import kotlin.math.roundToInt

/**
 * 原生视频帧提取器 - Android实现
 * 使用MediaMetadataRetriever进行高性能视频帧提取
 */
class NativeVideoExtractor : FlutterPlugin, MethodCallHandler {
    private lateinit var channel: MethodChannel
    private val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())

    override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(flutterPluginBinding.binaryMessenger, "native_video_extractor")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        scope.cancel()
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "extractFrames" -> extractFrames(call, result)
            "getVideoInfo" -> getVideoInfo(call, result)
            else -> result.notImplemented()
        }
    }

    /**
     * 提取视频帧
     */
    private fun extractFrames(call: MethodCall, result: Result) {
        val videoPath = call.argument<String>("videoPath")
        val frameIndices = call.argument<List<Int>>("frameIndices")
        val targetWidth = call.argument<Int>("targetWidth") ?: 320
        val targetHeight = call.argument<Int>("targetHeight") ?: 320
        val quality = call.argument<Int>("quality") ?: 80

        if (videoPath == null || frameIndices == null) {
            result.error("INVALID_ARGUMENTS", "Invalid arguments", null)
            return
        }

        // 异步处理，避免阻塞UI线程
        scope.launch {
            try {
                val frames = extractFramesSync(videoPath, frameIndices, targetWidth, targetHeight, quality)
                withContext(Dispatchers.Main) {
                    result.success(mapOf("frames" to frames))
                }
            } catch (e: Exception) {
                withContext(Dispatchers.Main) {
                    result.error("EXTRACTION_FAILED", e.message, null)
                }
            }
        }
    }

    /**
     * 同步提取帧
     */
    private suspend fun extractFramesSync(
        videoPath: String,
        frameIndices: List<Int>,
        targetWidth: Int,
        targetHeight: Int,
        quality: Int
    ): List<Map<String, Any>> = withContext(Dispatchers.IO) {
        
        val retriever = MediaMetadataRetriever()
        val frames = mutableListOf<Map<String, Any>>()
        
        try {
            retriever.setDataSource(videoPath)
            
            // 获取视频信息
            val durationStr = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
            val duration = durationStr?.toLongOrNull() ?: 0L
            val fps = getFps(retriever)
            
            for (frameIndex in frameIndices) {
                try {
                    // 计算时间戳（微秒）
                    val timeUs = (frameIndex * 1_000_000L / fps).roundToInt().toLong()
                    
                    // 提取帧
                    val bitmap = retriever.getFrameAtTime(
                        timeUs,
                        MediaMetadataRetriever.OPTION_CLOSEST_SYNC
                    )
                    
                    if (bitmap != null) {
                        // 缩放到目标尺寸
                        val scaledBitmap = ThumbnailUtils.extractThumbnail(
                            bitmap,
                            targetWidth,
                            targetHeight,
                            ThumbnailUtils.OPTIONS_RECYCLE_INPUT
                        )
                        
                        // 转换为JPEG字节数组
                        val outputStream = ByteArrayOutputStream()
                        scaledBitmap.compress(Bitmap.CompressFormat.JPEG, quality, outputStream)
                        val jpegBytes = outputStream.toByteArray()
                        
                        val frameData = mapOf(
                            "bytes" to jpegBytes,
                            "width" to scaledBitmap.width,
                            "height" to scaledBitmap.height,
                            "frameIndex" to frameIndex,
                            "timestamp" to (timeUs / 1_000_000.0)
                        )
                        
                        frames.add(frameData)
                        
                        // 清理资源
                        scaledBitmap.recycle()
                        outputStream.close()
                    }
                } catch (e: Exception) {
                    // 跳过失败的帧
                    println("Failed to extract frame at index $frameIndex: ${e.message}")
                    continue
                }
            }
        } finally {
            try {
                retriever.release()
            } catch (e: Exception) {
                // 忽略释放异常
            }
        }
        
        frames
    }

    /**
     * 获取视频信息
     */
    private fun getVideoInfo(call: MethodCall, result: Result) {
        val videoPath = call.argument<String>("videoPath")
        
        if (videoPath == null) {
            result.error("INVALID_ARGUMENTS", "Invalid arguments", null)
            return
        }

        scope.launch {
            try {
                val info = getVideoInfoSync(videoPath)
                withContext(Dispatchers.Main) {
                    result.success(info)
                }
            } catch (e: Exception) {
                withContext(Dispatchers.Main) {
                    result.error("INFO_FAILED", e.message, null)
                }
            }
        }
    }

    /**
     * 同步获取视频信息
     */
    private suspend fun getVideoInfoSync(videoPath: String): Map<String, Any> = withContext(Dispatchers.IO) {
        val retriever = MediaMetadataRetriever()
        
        try {
            retriever.setDataSource(videoPath)
            
            val durationStr = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
            val widthStr = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
            val heightStr = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
            
            val duration = (durationStr?.toLongOrNull() ?: 0L) / 1000.0 // 转换为秒
            val width = widthStr?.toIntOrNull() ?: 0
            val height = heightStr?.toIntOrNull() ?: 0
            val fps = getFps(retriever)
            val frameCount = (duration * fps).roundToInt()
            
            mapOf(
                "duration" to duration,
                "fps" to fps,
                "frameCount" to frameCount,
                "width" to width,
                "height" to height
            )
        } finally {
            try {
                retriever.release()
            } catch (e: Exception) {
                // 忽略释放异常
            }
        }
    }

    /**
     * 获取视频帧率
     */
    private fun getFps(retriever: MediaMetadataRetriever): Double {
        return try {
            // 尝试获取帧率
            val frameRateStr = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_CAPTURE_FRAMERATE)
            frameRateStr?.toDoubleOrNull() ?: 30.0 // 默认30fps
        } catch (e: Exception) {
            30.0 // 默认30fps
        }
    }
}