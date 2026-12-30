# ClipHoop Android Release R8 / ProGuard rules

# Preserve Tauri v2 mobile plugins, annotations, and Jackson @InvokeArg DTOs
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod
-keep @app.tauri.annotation.TauriPlugin class * { *; }
-keep @app.tauri.annotation.InvokeArg class * { *; }
-keep class com.cliphoop.app.MainActivity { *; }
-keep class com.cliphoop.app.media.ClipHoopMediaPlugin { *; }
-keep class com.cliphoop.app.media.ClipHoopAnalysisService { *; }
-keep class com.cliphoop.app.media.**Args { *; }
-keep class com.cliphoop.app.media.ExportSegmentArg { *; }
-keep class app.tauri.** { *; }

# Keep Media3 reflection / custom codecs safely
-dontwarn androidx.media3.**
-dontwarn com.fasterxml.jackson.**
