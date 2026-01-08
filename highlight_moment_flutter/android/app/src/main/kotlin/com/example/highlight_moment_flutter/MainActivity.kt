package com.example.highlight_moment_flutter

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        
        // 注册 TFLite 推理插件
        flutterEngine.plugins.add(TFLiteInferencePlugin())
        
        // 注册原生视频提取插件
        flutterEngine.plugins.add(NativeVideoExtractor())
    }
}
