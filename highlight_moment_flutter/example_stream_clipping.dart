/// 流式剪辑功能使用示例
/// 
/// 本示例展示如何使用流式剪辑功能，在检测到进球的同时立即开始剪辑
library;

import 'package:flutter/material.dart';
import 'lib/services/video_analysis_service.dart';
import 'lib/services/inference_service.dart';
import 'lib/services/goal_detection_service.dart';
import 'lib/models/detection_models.dart';

void main() {
  runApp(const StreamClippingExample());
}

class StreamClippingExample extends StatefulWidget {
  const StreamClippingExample({super.key});

  @override
  State<StreamClippingExample> createState() => _StreamClippingExampleState();
}

class _StreamClippingExampleState extends State<StreamClippingExample> {
  late VideoAnalysisService _videoAnalysisService;
  String _statusMessage = '准备就绪';
  int _goalsDetected = 0;
  int _clipsGenerated = 0;
  double _progress = 0.0;

  @override
  void initState() {
    super.initState();
    _initializeServices();
  }

  /// 初始化服务
  void _initializeServices() {
    // 创建配置
    const config = DetectorConfig(
      inferenceSize: 480,
      frameSkip: 5,
      confThresBall: 0.4,
      confThresRim: 0.3,  // 优化: 降低默认篮筐置信度
      debugMode: true,
    );

    // 创建推理服务
    final inferenceService = InferenceService(
      inputSize: config.inferenceSize,
    );

    // 创建进球检测服务
    final goalDetectionService = GoalDetectionService(
      config: config,
    );

    // 创建视频分析服务
    _videoAnalysisService = VideoAnalysisService(
      inferenceService: inferenceService,
      goalDetectionService: goalDetectionService,
      config: config,
    );

    // 监听进度更新
    _videoAnalysisService.progressStream.listen((progress) {
      setState(() {
        _statusMessage = progress.message;
        _goalsDetected = progress.goalsDetected;
        _clipsGenerated = _videoAnalysisService.generatedClips.length;
        _progress = progress.progress;
      });
    });
  }

  /// 开始分析（启用流式剪辑）
  Future<void> _analyzeWithStreamClipping(String videoPath) async {
    try {
      setState(() {
        _statusMessage = '开始分析...';
        _goalsDetected = 0;
        _clipsGenerated = 0;
        _progress = 0.0;
      });

      // 启用流式剪辑（默认）
      final goals = await _videoAnalysisService.analyzeVideo(
        videoPath,
        enableStreamClipping: true, // 关键参数
      );

      // 获取生成的剪辑
      final clips = _videoAnalysisService.generatedClips;

      setState(() {
        _statusMessage = '分析完成！';
        _goalsDetected = goals.length;
        _clipsGenerated = clips.length;
        _progress = 1.0;
      });

      // 显示结果
      _showResults(goals, clips);
    } catch (e) {
      setState(() {
        _statusMessage = '分析失败: $e';
      });
    }
  }

  /// 开始分析（禁用流式剪辑，传统方式）
  Future<void> _analyzeWithoutStreamClipping(String videoPath) async {
    try {
      setState(() {
        _statusMessage = '开始分析...';
        _goalsDetected = 0;
        _clipsGenerated = 0;
        _progress = 0.0;
      });

      // 禁用流式剪辑
      final goals = await _videoAnalysisService.analyzeVideo(
        videoPath,
        enableStreamClipping: false,
      );

      setState(() {
        _statusMessage = '检测完成，开始生成剪辑...';
        _goalsDetected = goals.length;
      });

      // 手动生成剪辑
      final clips = await _videoAnalysisService.generateClips(
        videoPath,
        goals,
      );

      setState(() {
        _statusMessage = '分析完成！';
        _clipsGenerated = clips.length;
        _progress = 1.0;
      });

      // 显示结果
      _showResults(goals, clips);
    } catch (e) {
      setState(() {
        _statusMessage = '分析失败: $e';
      });
    }
  }

  /// 显示结果
  void _showResults(List<GoalEvent> goals, List<VideoClip> clips) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('分析完成'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('检测到进球: ${goals.length} 个'),
            Text('生成剪辑: ${clips.length} 个'),
            const SizedBox(height: 16),
            const Text('剪辑列表:', style: TextStyle(fontWeight: FontWeight.bold)),
            ...clips.map((clip) => Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '进球时间: ${clip.goalEvent.timestamp.toStringAsFixed(2)}s\n'
                '文件: ${clip.filePath}',
                style: const TextStyle(fontSize: 12),
              ),
            )),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(
          title: const Text('流式剪辑示例'),
        ),
        body: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 状态显示
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '状态: $_statusMessage',
                        style: const TextStyle(fontSize: 16),
                      ),
                      const SizedBox(height: 8),
                      Text('检测到进球: $_goalsDetected 个'),
                      Text('已生成剪辑: $_clipsGenerated 个'),
                      const SizedBox(height: 16),
                      LinearProgressIndicator(value: _progress),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),

              // 说明文字
              const Text(
                '流式剪辑 vs 传统方式',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                '流式剪辑: 检测到进球立即开始剪辑，检测和剪辑并行处理\n'
                '传统方式: 等待所有检测完成后，再批量生成剪辑',
                style: TextStyle(fontSize: 14, color: Colors.grey),
              ),
              const SizedBox(height: 24),

              // 按钮
              ElevatedButton.icon(
                onPressed: () {
                  // 这里应该选择视频文件
                  // 为了示例，使用硬编码路径
                  _analyzeWithStreamClipping('/path/to/video.mp4');
                },
                icon: const Icon(Icons.flash_on),
                label: const Text('使用流式剪辑（推荐）'),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.all(16),
                  backgroundColor: Colors.green,
                ),
              ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                onPressed: () {
                  _analyzeWithoutStreamClipping('/path/to/video.mp4');
                },
                icon: const Icon(Icons.slow_motion_video),
                label: const Text('使用传统方式'),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.all(16),
                ),
              ),
              const SizedBox(height: 24),

              // 性能对比
              const Card(
                color: Colors.blue,
                child: Padding(
                  padding: EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '性能对比 (60秒视频)',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      SizedBox(height: 8),
                      Text(
                        '传统方式: 检测60秒 + 剪辑30秒 = 90秒\n'
                        '流式方式: max(60秒, 30秒) ≈ 65秒\n'
                        '节省时间: 约 28%',
                        style: TextStyle(color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _videoAnalysisService.dispose();
    super.dispose();
  }
}
