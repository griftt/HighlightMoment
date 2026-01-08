import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    
    // 注册 CoreML 推理插件（包含视频提取功能）
    CoreMLInferencePlugin.register(with: self.registrar(forPlugin: "CoreMLInferencePlugin")!)
    
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
