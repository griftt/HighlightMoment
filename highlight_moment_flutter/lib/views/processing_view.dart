/// 视频处理界面
/// 显示分析进度和结果
library;

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:photo_manager/photo_manager.dart';
import 'dart:io';

import '../models/detection_models.dart';
import '../services/inference_service.dart';
import '../services/goal_detection_service.dart';
import '../services/video_analysis_service.dart';
import '../providers/settings_provider.dart';

class ProcessingView extends StatefulWidget {
  final String videoPath;
  
  const ProcessingView({
    super.key,
    required this.videoPath,
  });

  @override
  State<ProcessingView> createState() => _ProcessingViewState();
}

class _ProcessingViewState extends State<ProcessingView> {
  // 服务
  late InferenceService _inferenceService;
  late GoalDetectionService _goalDetectionService;
  late VideoAnalysisService _videoAnalysisService;
  
  // 状态
  AnalysisProgress _progress = AnalysisProgress.initial();
  List<GoalEvent> _goals = [];
  List<VideoClip> _clips = [];
  final List<String> _logs = [];
  String? _errorMessage;
  
  // 订阅
  StreamSubscription? _progressSubscription;
  StreamSubscription? _goalSubscription;
  StreamSubscription? _logSubscription;
  
  // 从 Provider 获取配置
  late DetectorConfig _config;
  
  // 节流控制（优化：减少UI更新频率）
  DateTime _lastProgressUpdate = DateTime.now();
  static const _progressUpdateInterval = Duration(milliseconds: 100);  // 每100ms更新一次
  
  @override
  void initState() {
    super.initState();
    // 从 Provider 获取配置
    _config = context.read<SettingsProvider>().config;
    _initServices();
    _startAnalysis();
  }
  
  void _initServices() {
    // 使用配置中的推理尺寸
    _inferenceService = InferenceService(inputSize: _config.inferenceSize);
    _goalDetectionService = GoalDetectionService(config: _config);
    _videoAnalysisService = VideoAnalysisService(
      inferenceService: _inferenceService,
      goalDetectionService: _goalDetectionService,
      config: _config,
    );
    
    // 监听进度（优化：节流更新，但确保 completed 状态立即更新）
    _progressSubscription = _videoAnalysisService.progressStream.listen((progress) {
      final now = DateTime.now();
      // 如果是完成状态或错误状态，立即更新
      if (progress.state == AnalysisState.completed || 
          progress.state == AnalysisState.error ||
          now.difference(_lastProgressUpdate) >= _progressUpdateInterval) {
        debugPrint('[ProcessingView] 进度更新: ${progress.state}, ${progress.message}');
        setState(() {
          _progress = progress;
        });
        _lastProgressUpdate = now;
      }
    });
    
    // 监听进球
    _goalSubscription = _goalDetectionService.goalStream.listen((goal) {
      setState(() {
        _goals = List.from(_goalDetectionService.goalEvents);
      });
    });
    
    // 监听日志（优化：限制日志数量）
    _logSubscription = _goalDetectionService.logStream.listen((log) {
      setState(() {
        _logs.add(log);
        // 限制日志数量为50条（从100减少到50）
        if (_logs.length > 50) {
          _logs.removeRange(0, _logs.length - 50);
        }
      });
    });
  }
  
  Future<void> _startAnalysis() async {
    try {
      // 分析视频
      final goals = await _videoAnalysisService.analyzeVideo(widget.videoPath);
      
      if (mounted) {
        setState(() {
          _goals = goals;
        });
      }
      
      debugPrint('[ProcessingView] 分析完成，检测到 ${goals.length} 个进球');
      
      // 生成剪辑
      if (goals.isNotEmpty) {
        final clips = await _videoAnalysisService.generateClips(
          widget.videoPath,
          goals,
        );
        
        if (mounted) {
          setState(() {
            _clips = clips;
          });
        }
        
        debugPrint('[ProcessingView] 剪辑生成完成，共 ${clips.length} 个剪辑');
        debugPrint('[ProcessingView] 当前状态: ${_progress.state}');
      } else {
        debugPrint('[ProcessingView] 没有检测到进球，跳过剪辑生成');
      }
    } catch (e) {
      debugPrint('[ProcessingView] 分析失败: $e');
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
        });
      }
    }
  }
  
  @override
  void dispose() {
    _progressSubscription?.cancel();
    _goalSubscription?.cancel();
    _logSubscription?.cancel();
    _videoAnalysisService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('视频分析'),
        backgroundColor: Colors.orange,
        foregroundColor: Colors.white,
        actions: [
          if (_progress.state == AnalysisState.analyzing ||
              _progress.state == AnalysisState.calibrating)
            IconButton(
              icon: const Icon(Icons.stop),
              onPressed: () {
                _videoAnalysisService.cancel();
              },
            ),
        ],
      ),
      body: Column(
        children: [
          // 进度区域（优化：使用 RepaintBoundary 隔离重绘）
          RepaintBoundary(
            child: _ProgressSection(progress: _progress),
          ),
          
          // 内容区域
          Expanded(
            child: _buildContent(),
          ),
        ],
      ),
    );
  }
  
  Widget _buildContent() {
    if (_errorMessage != null) {
      return _ErrorView(message: _errorMessage!);
    }
    
    switch (_progress.state) {
      case AnalysisState.completed:
        return _ResultsView(
          goals: _goals,
          clips: _clips,
          logs: _logs,
        );
      default:
        return _LogsView(logs: _logs);
    }
  }
}

/// 进度区域
class _ProgressSection extends StatelessWidget {
  final AnalysisProgress progress;
  
  const _ProgressSection({required this.progress});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 10,
          ),
        ],
      ),
      child: Column(
        children: [
          // 状态图标
          _buildStateIcon(),
          
          const SizedBox(height: 16),
          
          // 进度条
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: LinearProgressIndicator(
              value: progress.progress,
              minHeight: 10,
              backgroundColor: Colors.grey.shade200,
              valueColor: AlwaysStoppedAnimation<Color>(
                _getStateColor(),
              ),
            ),
          ),
          
          const SizedBox(height: 12),
          
          // 状态文本
          Text(
            progress.message,
            style: TextStyle(
              fontSize: 14,
              color: Colors.grey.shade700,
            ),
          ),
          
          const SizedBox(height: 8),
          
          // 统计信息
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _StatBadge(
                icon: Icons.sports_basketball,
                label: '进球',
                value: '${progress.goalsDetected}',
              ),
              const SizedBox(width: 20),
              _StatBadge(
                icon: Icons.movie,
                label: '帧',
                value: '${progress.currentFrame}/${progress.totalFrames}',
              ),
            ],
          ),
        ],
      ),
    );
  }
  
  Widget _buildStateIcon() {
    IconData icon;
    Color color;
    
    switch (progress.state) {
      case AnalysisState.loadingModel:
        icon = Icons.downloading;
        color = Colors.blue;
        break;
      case AnalysisState.calibrating:
        icon = Icons.tune;
        color = Colors.amber;
        break;
      case AnalysisState.analyzing:
        icon = Icons.analytics;
        color = Colors.orange;
        break;
      case AnalysisState.generatingClips:
        icon = Icons.content_cut;
        color = Colors.purple;
        break;
      case AnalysisState.completed:
        icon = Icons.check_circle;
        color = Colors.green;
        break;
      case AnalysisState.error:
        icon = Icons.error;
        color = Colors.red;
        break;
      default:
        icon = Icons.hourglass_empty;
        color = Colors.grey;
    }
    
    return Icon(icon, size: 48, color: color);
  }
  
  Color _getStateColor() {
    switch (progress.state) {
      case AnalysisState.loadingModel:
        return Colors.blue;
      case AnalysisState.calibrating:
        return Colors.amber;
      case AnalysisState.analyzing:
        return Colors.orange;
      case AnalysisState.generatingClips:
        return Colors.purple;
      case AnalysisState.completed:
        return Colors.green;
      case AnalysisState.error:
        return Colors.red;
      default:
        return Colors.grey;
    }
  }
}

/// 统计徽章
class _StatBadge extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  
  const _StatBadge({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.orange.shade50,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: Colors.orange),
          const SizedBox(width: 6),
          Text(
            '$label: $value',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

/// 日志视图
class _LogsView extends StatelessWidget {
  final List<String> logs;
  
  const _LogsView({required this.logs});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.grey.shade900,
        borderRadius: BorderRadius.circular(12),
      ),
      child: ListView.builder(
        itemCount: logs.length,
        itemBuilder: (context, index) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(
              logs[index],
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: Colors.green,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 结果视图
class _ResultsView extends StatelessWidget {
  final List<GoalEvent> goals;
  final List<VideoClip> clips;
  final List<String> logs;
  
  const _ResultsView({
    required this.goals,
    required this.clips,
    required this.logs,
  });

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          TabBar(
            labelColor: Colors.orange,
            unselectedLabelColor: Colors.grey,
            indicatorColor: Colors.orange,
            tabs: [
              Tab(text: '剪辑 (${clips.length})'),
              Tab(text: '日志 (${logs.length})'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                // 剪辑列表
                _ClipsListView(clips: clips),
                // 日志
                _LogsView(logs: logs),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 剪辑列表
class _ClipsListView extends StatelessWidget {
  final List<VideoClip> clips;
  
  const _ClipsListView({required this.clips});

  @override
  Widget build(BuildContext context) {
    if (clips.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.videocam_off, size: 64, color: Colors.grey),
            SizedBox(height: 16),
            Text('未检测到进球', style: TextStyle(color: Colors.grey)),
          ],
        ),
      );
    }
    
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: clips.length,
      itemBuilder: (context, index) {
        final clip = clips[index];
        return _ClipCard(clip: clip, index: index);
      },
    );
  }
}

/// 剪辑卡片
class _ClipCard extends StatelessWidget {
  final VideoClip clip;
  final int index;
  
  const _ClipCard({
    required this.clip,
    required this.index,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
      child: ListTile(
        leading: Container(
          width: 50,
          height: 50,
          decoration: BoxDecoration(
            color: Colors.orange.shade100,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Center(
            child: Text(
              '${index + 1}',
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Colors.orange,
              ),
            ),
          ),
        ),
        title: Text('进球 #${index + 1}'),
        subtitle: Text(
          '时间: ${clip.goalEvent.timestamp.toStringAsFixed(1)}s\n'
          '时长: ${clip.duration.toStringAsFixed(1)}s',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.play_circle_fill, color: Colors.orange),
              onPressed: () => _playClip(context, clip),
            ),
            IconButton(
              icon: const Icon(Icons.share, color: Colors.grey),
              onPressed: () => _shareClip(clip),
            ),
          ],
        ),
      ),
    );
  }
  
  void _playClip(BuildContext context, VideoClip clip) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _VideoPlayerView(
          videoPath: clip.filePath,
          goalEvent: clip.goalEvent,
        ),
      ),
    );
  }
  
  void _shareClip(VideoClip clip) {
    // 使用 share_plus 分享
    Share.shareXFiles(
      [XFile(clip.filePath)],
      text: '进球精彩瞬间 - ${clip.goalEvent.timestamp.toStringAsFixed(1)}s',
    );
  }
}

/// 视频播放器（增强版：支持保存到相册）
class _VideoPlayerView extends StatefulWidget {
  final String videoPath;
  final GoalEvent goalEvent;
  
  const _VideoPlayerView({
    required this.videoPath,
    required this.goalEvent,
  });

  @override
  State<_VideoPlayerView> createState() => _VideoPlayerViewState();
}

class _VideoPlayerViewState extends State<_VideoPlayerView> {
  late VideoPlayerController _controller;
  bool _isSaving = false;
  
  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.file(File(widget.videoPath))
      ..initialize().then((_) {
        setState(() {});
        _controller.play();
        _controller.setLooping(true);  // 循环播放
      });
  }
  
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('进球 ${widget.goalEvent.timestamp.toStringAsFixed(1)}s'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        actions: [
          // 分享按钮
          IconButton(
            icon: const Icon(Icons.share),
            onPressed: _shareVideo,
            tooltip: '分享',
          ),
          // 保存到相册按钮
          IconButton(
            icon: _isSaving 
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.download),
            onPressed: _isSaving ? null : _saveToGallery,
            tooltip: '保存到相册',
          ),
        ],
      ),
      backgroundColor: Colors.black,
      body: Column(
        children: [
          // 视频播放器
          Expanded(
            child: Center(
              child: _controller.value.isInitialized
                  ? AspectRatio(
                      aspectRatio: _controller.value.aspectRatio,
                      child: VideoPlayer(_controller),
                    )
                  : const CircularProgressIndicator(),
            ),
          ),
          
          // 控制栏
          _buildControlBar(),
        ],
      ),
    );
  }
  
  /// 构建控制栏
  Widget _buildControlBar() {
    return Container(
      color: Colors.black87,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 进度条
          VideoProgressIndicator(
            _controller,
            allowScrubbing: true,
            colors: const VideoProgressColors(
              playedColor: Colors.orange,
              bufferedColor: Colors.grey,
              backgroundColor: Colors.white24,
            ),
          ),
          
          const SizedBox(height: 12),
          
          // 控制按钮
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // 后退5秒
              IconButton(
                icon: const Icon(Icons.replay_5, color: Colors.white),
                onPressed: () {
                  final position = _controller.value.position;
                  _controller.seekTo(position - const Duration(seconds: 5));
                },
              ),
              
              const SizedBox(width: 20),
              
              // 播放/暂停
              IconButton(
                icon: Icon(
                  _controller.value.isPlaying ? Icons.pause : Icons.play_arrow,
                  color: Colors.white,
                  size: 36,
                ),
                onPressed: () {
                  setState(() {
                    _controller.value.isPlaying
                        ? _controller.pause()
                        : _controller.play();
                  });
                },
              ),
              
              const SizedBox(width: 20),
              
              // 前进5秒
              IconButton(
                icon: const Icon(Icons.forward_5, color: Colors.white),
                onPressed: () {
                  final position = _controller.value.position;
                  _controller.seekTo(position + const Duration(seconds: 5));
                },
              ),
            ],
          ),
          
          // 时间显示
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '${_formatDuration(_controller.value.position)} / ${_formatDuration(_controller.value.duration)}',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
  
  /// 格式化时长
  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final minutes = twoDigits(duration.inMinutes.remainder(60));
    final seconds = twoDigits(duration.inSeconds.remainder(60));
    return '$minutes:$seconds';
  }
  
  /// 分享视频
  void _shareVideo() {
    Share.shareXFiles(
      [XFile(widget.videoPath)],
      text: '进球精彩瞬间 - ${widget.goalEvent.timestamp.toStringAsFixed(1)}s',
    );
  }
  
  /// 保存到相册
  Future<void> _saveToGallery() async {
    setState(() {
      _isSaving = true;
    });
    
    try {
      // 请求权限
      final permission = await PhotoManager.requestPermissionExtend();
      if (!permission.isAuth) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('需要相册权限才能保存视频'),
              backgroundColor: Colors.red,
            ),
          );
        }
        return;
      }
      
      // 保存到相册
      final file = File(widget.videoPath);
      final asset = await PhotoManager.editor.saveVideo(
        file,
        title: 'goal_${widget.goalEvent.timestamp.toStringAsFixed(0)}s.mp4',
      );
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Row(
              children: [
                Icon(Icons.check_circle, color: Colors.white),
                SizedBox(width: 12),
                Text('已保存到相册'),
              ],
            ),
            backgroundColor: Colors.green,
            duration: Duration(seconds: 2),
          ),
        );
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('保存失败'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('保存失败: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
      debugPrint('保存到相册失败: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }
}

/// 错误视图
class _ErrorView extends StatelessWidget {
  final String message;
  
  const _ErrorView({required this.message});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.error_outline,
              size: 64,
              color: Colors.red,
            ),
            const SizedBox(height: 16),
            const Text(
              '分析失败',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.grey.shade600,
              ),
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('返回'),
            ),
          ],
        ),
      ),
    );
  }
}
