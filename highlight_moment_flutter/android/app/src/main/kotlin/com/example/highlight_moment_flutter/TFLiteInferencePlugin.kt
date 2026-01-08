package com.example.highlight_moment_flutter

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.tensorflow.lite.Interpreter
import org.tensorflow.lite.gpu.GpuDelegate
import org.tensorflow.lite.nnapi.NnApiDelegate
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.MappedByteBuffer
import java.nio.channels.FileChannel
import kotlin.math.max
import kotlin.math.min

/**
 * TensorFlow Lite 推理插件
 * 支持 GPU 和 NNAPI 硬件加速
 */
class TFLiteInferencePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    
    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    
    private var interpreter: Interpreter? = null
    private var gpuDelegate: GpuDelegate? = null
    private var nnApiDelegate: NnApiDelegate? = null
    
    private var inputSize: Int = 640
    private var accelerator: String = "CPU"
    
    private val classLabels = listOf("basketball", "rim")
    private val numClasses = 2
    
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "com.highlightmoment/tflite")
        channel.setMethodCallHandler(this)
        context = binding.applicationContext
    }
    
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        dispose()
    }
    
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "loadModel" -> loadModel(call, result)
            "detect" -> detect(call, result)
            "dispose" -> {
                dispose()
                result.success(mapOf("success" to true))
            }
            else -> result.notImplemented()
        }
    }
    
    private fun loadModel(call: MethodCall, result: MethodChannel.Result) {
        val modelName = call.argument<String>("modelName") ?: "best"
        inputSize = call.argument<Int>("inputSize") ?: 640
        
        Thread {
            try {
                // 加载模型文件
                val modelBuffer = loadModelFile(modelName)
                
                val options = Interpreter.Options()
                options.setNumThreads(4)
                
                // 检测是否是模拟器
                val isEmulator = android.os.Build.FINGERPRINT.contains("generic") ||
                    android.os.Build.MODEL.contains("Emulator") ||
                    android.os.Build.MODEL.contains("Android SDK") ||
                    android.os.Build.MANUFACTURER.contains("Genymotion") ||
                    android.os.Build.PRODUCT.contains("sdk") ||
                    android.os.Build.HARDWARE.contains("goldfish") ||
                    android.os.Build.HARDWARE.contains("ranchu")
                
                var delegateSuccess = false
                
                // 模拟器上跳过 GPU 加速（避免 OpenGL 问题）
                if (!isEmulator) {
                    // 尝试 GPU 加速
                    try {
                        val compatList = org.tensorflow.lite.gpu.CompatibilityList()
                        if (compatList.isDelegateSupportedOnThisDevice) {
                            val gpuOptions = compatList.bestOptionsForThisDevice
                            gpuDelegate = GpuDelegate(gpuOptions)
                            options.addDelegate(gpuDelegate)
                            accelerator = "GPU"
                            delegateSuccess = true
                        }
                    } catch (e: Exception) {
                        gpuDelegate?.close()
                        gpuDelegate = null
                    }
                    
                    // GPU 失败则尝试 NNAPI
                    if (!delegateSuccess) {
                        try {
                            nnApiDelegate = NnApiDelegate()
                            options.addDelegate(nnApiDelegate)
                            accelerator = "NNAPI"
                            delegateSuccess = true
                        } catch (e: Exception) {
                            nnApiDelegate?.close()
                            nnApiDelegate = null
                            accelerator = "CPU"
                        }
                    }
                } else {
                    android.util.Log.i("TFLitePlugin", "检测到模拟器，使用 CPU 模式")
                    accelerator = "CPU"
                }
                
                // 创建解释器
                interpreter = Interpreter(modelBuffer, options)
                
                // 返回结果
                android.os.Handler(android.os.Looper.getMainLooper()).post {
                    result.success(mapOf(
                        "success" to true,
                        "accelerator" to accelerator
                    ))
                }
            } catch (e: Exception) {
                // 如果带 delegate 失败，回退到纯 CPU
                gpuDelegate?.close()
                gpuDelegate = null
                nnApiDelegate?.close()
                nnApiDelegate = null
                
                try {
                    val modelBuffer = loadModelFile(call.argument<String>("modelName") ?: "best")
                    val cpuOptions = Interpreter.Options()
                    cpuOptions.setNumThreads(4)
                    interpreter = Interpreter(modelBuffer, cpuOptions)
                    accelerator = "CPU"
                    
                    android.os.Handler(android.os.Looper.getMainLooper()).post {
                        result.success(mapOf(
                            "success" to true,
                            "accelerator" to accelerator
                        ))
                    }
                } catch (e2: Exception) {
                    android.os.Handler(android.os.Looper.getMainLooper()).post {
                        result.success(mapOf(
                            "success" to false,
                            "error" to e2.message
                        ))
                    }
                }
            }
        }.start()
    }
    
    private fun loadModelFile(modelName: String): MappedByteBuffer {
        // 从 assets 加载模型
        val assetFileDescriptor = context.assets.openFd("$modelName.tflite")
        val inputStream = FileInputStream(assetFileDescriptor.fileDescriptor)
        val fileChannel = inputStream.channel
        val startOffset = assetFileDescriptor.startOffset
        val declaredLength = assetFileDescriptor.declaredLength
        return fileChannel.map(FileChannel.MapMode.READ_ONLY, startOffset, declaredLength)
    }

    
    private fun detect(call: MethodCall, result: MethodChannel.Result) {
        val interpreter = this.interpreter
        if (interpreter == null) {
            result.success(mapOf("success" to false, "error" to "Model not loaded"))
            return
        }
        
        val imageBytes = call.argument<ByteArray>("imageBytes")
        val width = call.argument<Int>("width") ?: inputSize
        val height = call.argument<Int>("height") ?: inputSize
        val confThreshold = call.argument<Double>("confThreshold") ?: 0.25
        val iouThreshold = call.argument<Double>("iouThreshold") ?: 0.45
        
        if (imageBytes == null) {
            result.success(mapOf("success" to false, "error" to "Invalid image data"))
            return
        }
        
        Thread {
            try {
                // 预处理图像
                val inputBuffer = preprocessImage(imageBytes, width, height)
                
                // 准备输出缓冲区
                // YOLO 输出格式: [1, 6, 8400] 或 [1, 8400, 6]
                // 6 = x, y, w, h, conf_class0, conf_class1
                val outputShape = interpreter.getOutputTensor(0).shape()
                val outputBuffer = Array(1) { Array(outputShape[1]) { FloatArray(outputShape[2]) } }
                
                // 运行推理
                interpreter.run(inputBuffer, outputBuffer)
                
                // 后处理
                val detections = postprocess(
                    outputBuffer[0],
                    outputShape,
                    confThreshold.toFloat(),
                    iouThreshold.toFloat()
                )
                
                // 返回结果
                android.os.Handler(android.os.Looper.getMainLooper()).post {
                    result.success(mapOf(
                        "success" to true,
                        "detections" to detections
                    ))
                }
            } catch (e: Exception) {
                android.os.Handler(android.os.Looper.getMainLooper()).post {
                    result.success(mapOf(
                        "success" to false,
                        "error" to e.message
                    ))
                }
            }
        }.start()
    }
    
    private fun preprocessImage(imageBytes: ByteArray, width: Int, height: Int): ByteBuffer {
        val inputBuffer = ByteBuffer.allocateDirect(1 * inputSize * inputSize * 3 * 4)
        inputBuffer.order(ByteOrder.nativeOrder())
        
        // 检查是否是原始 RGB 数据（允许一定误差）
        val expectedRgbSize = width * height * 3
        val isRawRgb = imageBytes.size >= expectedRgbSize * 0.9 && imageBytes.size <= expectedRgbSize * 1.1
        
        if (isRawRgb && width > 0 && height > 0) {
            // 原始 RGB 数据，需要缩放到 inputSize x inputSize
            for (y in 0 until inputSize) {
                for (x in 0 until inputSize) {
                    // 双线性插值的简化版本：最近邻采样
                    val srcX = (x * width / inputSize).coerceIn(0, width - 1)
                    val srcY = (y * height / inputSize).coerceIn(0, height - 1)
                    val srcIdx = (srcY * width + srcX) * 3
                    
                    // 边界检查
                    if (srcIdx + 2 < imageBytes.size) {
                        // 归一化到 [0, 1]
                        val r = (imageBytes[srcIdx].toInt() and 0xFF) / 255.0f
                        val g = (imageBytes[srcIdx + 1].toInt() and 0xFF) / 255.0f
                        val b = (imageBytes[srcIdx + 2].toInt() and 0xFF) / 255.0f
                        
                        inputBuffer.putFloat(r)
                        inputBuffer.putFloat(g)
                        inputBuffer.putFloat(b)
                    } else {
                        // 越界时填充灰色
                        inputBuffer.putFloat(0.5f)
                        inputBuffer.putFloat(0.5f)
                        inputBuffer.putFloat(0.5f)
                    }
                }
            }
        } else {
            // 尝试解码为图像（JPEG/PNG等格式）
            val bitmap = BitmapFactory.decodeByteArray(imageBytes, 0, imageBytes.size)
            if (bitmap != null) {
                val scaledBitmap = Bitmap.createScaledBitmap(bitmap, inputSize, inputSize, true)
                for (y in 0 until inputSize) {
                    for (x in 0 until inputSize) {
                        val pixel = scaledBitmap.getPixel(x, y)
                        inputBuffer.putFloat(((pixel shr 16) and 0xFF) / 255.0f)  // R
                        inputBuffer.putFloat(((pixel shr 8) and 0xFF) / 255.0f)   // G
                        inputBuffer.putFloat((pixel and 0xFF) / 255.0f)           // B
                    }
                }
                if (scaledBitmap != bitmap) scaledBitmap.recycle()
                bitmap.recycle()
            } else {
                // 无法解码，填充灰色
                android.util.Log.w("TFLitePlugin", "无法解码图像，填充灰色。输入大小: ${imageBytes.size}, 期望RGB大小: $expectedRgbSize")
                for (i in 0 until inputSize * inputSize * 3) {
                    inputBuffer.putFloat(0.5f)
                }
            }
        }
        
        inputBuffer.rewind()
        return inputBuffer
    }
    
    private fun postprocess(
        output: Array<FloatArray>,
        outputShape: IntArray,
        confThreshold: Float,
        iouThreshold: Float
    ): List<Map<String, Any>> {
        val detections = mutableListOf<Map<String, Any>>()
        
        // 判断输出格式
        val isTransposed = outputShape[1] == 6  // [1, 6, 8400]
        val numDetections = if (isTransposed) outputShape[2] else outputShape[1]
        
        for (i in 0 until numDetections) {
            val x: Float
            val y: Float
            val w: Float
            val h: Float
            val scores: FloatArray
            
            if (isTransposed) {
                // [1, 6, 8400] 格式
                x = output[0][i]
                y = output[1][i]
                w = output[2][i]
                h = output[3][i]
                scores = FloatArray(numClasses) { c -> output[4 + c][i] }
            } else {
                // [1, 8400, 6] 格式
                x = output[i][0]
                y = output[i][1]
                w = output[i][2]
                h = output[i][3]
                scores = FloatArray(numClasses) { c -> output[i][4 + c] }
            }
            
            // 找到最高置信度的类别
            var maxScore = 0f
            var maxClassId = 0
            for (c in 0 until numClasses) {
                if (scores[c] > maxScore) {
                    maxScore = scores[c]
                    maxClassId = c
                }
            }
            
            if (maxScore >= confThreshold) {
                // 转换为归一化坐标 (x, y, width, height)
                val boxX = (x - w / 2) / inputSize
                val boxY = (y - h / 2) / inputSize
                val boxW = w / inputSize
                val boxH = h / inputSize
                
                detections.add(mapOf(
                    "classId" to maxClassId,
                    "confidence" to maxScore.toDouble(),
                    "x" to boxX.toDouble().coerceIn(0.0, 1.0),
                    "y" to boxY.toDouble().coerceIn(0.0, 1.0),
                    "width" to boxW.toDouble().coerceIn(0.0, 1.0),
                    "height" to boxH.toDouble().coerceIn(0.0, 1.0)
                ))
            }
        }
        
        // 应用 NMS
        return nonMaxSuppression(detections, iouThreshold)
    }
    
    private fun nonMaxSuppression(
        detections: List<Map<String, Any>>,
        iouThreshold: Float
    ): List<Map<String, Any>> {
        if (detections.isEmpty()) return emptyList()
        
        // 按置信度排序
        val sorted = detections.sortedByDescending { it["confidence"] as Double }
        val results = mutableListOf<Map<String, Any>>()
        val suppressed = BooleanArray(sorted.size)
        
        for (i in sorted.indices) {
            if (suppressed[i]) continue
            results.add(sorted[i])
            
            for (j in (i + 1) until sorted.size) {
                if (suppressed[j]) continue
                if (sorted[i]["classId"] != sorted[j]["classId"]) continue
                
                val iou = calculateIoU(sorted[i], sorted[j])
                if (iou > iouThreshold) {
                    suppressed[j] = true
                }
            }
        }
        
        return results
    }
    
    private fun calculateIoU(a: Map<String, Any>, b: Map<String, Any>): Float {
        val ax = a["x"] as Double
        val ay = a["y"] as Double
        val aw = a["width"] as Double
        val ah = a["height"] as Double
        
        val bx = b["x"] as Double
        val by = b["y"] as Double
        val bw = b["width"] as Double
        val bh = b["height"] as Double
        
        val x1 = max(ax, bx)
        val y1 = max(ay, by)
        val x2 = min(ax + aw, bx + bw)
        val y2 = min(ay + ah, by + bh)
        
        val intersection = max(0.0, x2 - x1) * max(0.0, y2 - y1)
        val areaA = aw * ah
        val areaB = bw * bh
        val union = areaA + areaB - intersection
        
        return if (union > 0) (intersection / union).toFloat() else 0f
    }
    
    private fun dispose() {
        interpreter?.close()
        interpreter = null
        gpuDelegate?.close()
        gpuDelegate = null
        nnApiDelegate?.close()
        nnApiDelegate = null
    }
}
