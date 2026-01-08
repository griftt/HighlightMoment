/// 测试原生视频提取器
/// 运行这个文件来测试原生视频提取功能
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'lib/services/native_video_extractor.dart';

void main() {
  runApp(MyApp());
}

class MyApp extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '原生视频提取器测试',
      theme: ThemeData(
        primarySwatch: Colors.blue,
      ),
      home: VideoExtractorTest(),
    );
  }
}

class VideoExtractorTest extends StatefulWidget {
  @override
  _VideoExtractorTestState createState() => _VideoExtractorTestState();
}

class _VideoExtractorTestState extends State<VideoExtractorTest> {
  String _status = '准备测试原生视频提取器...';
  List<String> _logs = [];

  void _addLog(String message) {
    setState(() {
      _logs.add('${DateTime.now().toString().substring(11, 19)}: $message');
      _status = message;
    });
    print('[VideoExtractorTest] $message');
  }

  Future<void> _testVideoExtractor() async {
    _addLog('🚀 开始测试原生视频提取器...');
    
    try {
      // 测试视频路径（需要替换为实际的视频文件路径）
      const testVideoPath = '/Users/grifftwu/IdeaProjects/ball-yolo/outputs/auto_mps_clips_batch_640/1111_goal_001_30s.mp4';
      
      _addLog('📹 测试视频: $testVideoPath');
      
      // 1. 测试获取视频信息
      _addLog('📊 步骤1: 获取视频信息...');
      final videoInfo = await NativeVideoExtractor.getVideoInfo(testVideoPath);
      
      _addLog('✅ 视频信息获取成功:');
      _addLog('   时长: ${videoInfo.duration.toStringAsFixed(1)}s');
      _addLog('   帧率: ${videoInfo.fps.toStringAsFixed(2)} fps');
      _addLog('   总帧数: ${videoInfo.frameCount}');
      _addLog('   分辨率: ${videoInfo.width}x${videoInfo.height}');
      
      // 2. 测试提取少量帧
      _addLog('🎞️ 步骤2: 提取测试帧...');
      final testFrameIndices = [0, 30, 60, 90, 120]; // 提取5帧
      
      final frames = await NativeVideoExtractor.extractFrames(
        videoPath: testVideoPath,
        frameIndices: testFrameIndices,
        targetWidth: 320,
        targetHeight: 320,
        quality: 80,
      );
      
      _addLog('✅ 帧提取成功: ${frames.length}/${testFrameIndices.length} 帧');
      
      for (int i = 0; i < frames.length; i++) {
        final frame = frames[i];
        _addLog('   帧${i + 1}: ${frame.width}x${frame.height}, ${frame.bytes.length} bytes, 时间戳: ${frame.timestamp.toStringAsFixed(2)}s');
      }
      
      // 3. 测试流式提取
      _addLog('🌊 步骤3: 测试流式提取...');
      int streamFrameCount = 0;
      
      await for (final frame in NativeVideoExtractor.extractFramesStream(
        videoPath: testVideoPath,
        fps: videoInfo.fps,
        frameSkip: 6,
        targetWidth: 320,
        targetHeight: 320,
        maxFrames: 10,
      )) {
        streamFrameCount++;
        if (streamFrameCount <= 3) {
          _addLog('   流式帧${streamFrameCount}: ${frame.width}x${frame.height}, ${frame.bytes.length} bytes');
        }
      }
      
      _addLog('✅ 流式提取完成: $streamFrameCount 帧');
      _addLog('🎉 所有测试通过！原生视频提取器工作正常');
      
    } catch (e) {
      _addLog('❌ 测试失败: $e');
      
      if (e is PlatformException) {
        _addLog('   错误代码: ${e.code}');
        _addLog('   错误消息: ${e.message}');
        _addLog('   错误详情: ${e.details}');
      }
      
      _addLog('💡 可能的原因:');
      _addLog('   1. 视频文件路径不存在');
      _addLog('   2. 视频格式不支持');
      _addLog('   3. 原生插件未正确注册');
      _addLog('   4. 权限问题');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('原生视频提取器测试'),
        backgroundColor: Colors.blue,
      ),
      body: Padding(
        padding: EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 状态显示
            Container(
              width: double.infinity,
              padding: EdgeInsets.all(16.0),
              decoration: BoxDecoration(
                color: Colors.grey[100],
                borderRadius: BorderRadius.circular(8.0),
              ),
              child: Text(
                _status,
                style: TextStyle(
                  fontSize: 16.0,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            
            SizedBox(height: 16.0),
            
            // 测试按钮
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _testVideoExtractor,
                child: Text('开始测试'),
                style: ElevatedButton.styleFrom(
                  padding: EdgeInsets.symmetric(vertical: 16.0),
                  textStyle: TextStyle(fontSize: 18.0),
                ),
              ),
            ),
            
            SizedBox(height: 16.0),
            
            // 日志显示
            Text(
              '测试日志:',
              style: TextStyle(
                fontSize: 18.0,
                fontWeight: FontWeight.bold,
              ),
            ),
            
            SizedBox(height: 8.0),
            
            Expanded(
              child: Container(
                width: double.infinity,
                padding: EdgeInsets.all(12.0),
                decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(8.0),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: _logs.map((log) => Padding(
                      padding: EdgeInsets.only(bottom: 4.0),
                      child: Text(
                        log,
                        style: TextStyle(
                          color: Colors.green[300],
                          fontFamily: 'monospace',
                          fontSize: 12.0,
                        ),
                      ),
                    )).toList(),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}