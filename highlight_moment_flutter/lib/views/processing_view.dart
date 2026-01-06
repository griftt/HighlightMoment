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
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/common/app_card.dart';
import '../widgets/common/app_button.dart';
import '../widgets/common/stat_badge.dart';
import '../widgets/common/app_progress.dart';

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
        actions: [
          if (_progress.state == AnalysisState.analyzing ||
              _progress.state == AnalysisState.calibrating)
            AppIconButton(
              icon: Icons.stop,
              onPressed: () {
                _videoAnalysisService.cancel();
              },
              tooltip: '停止分析',
            ),
          const SizedBox(width: AppSizes.spacingM),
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
      padding: const EdgeInsets.all(AppSizes.spacingXL),
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: AppColors.cardShadow,
      ),
      child: Column(
        children: [
          // 状态图标和标题
          Row(
            children: [
              _buildStateIcon(),
              const SizedBox(width: AppSizes.spacingL),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _getStateTitle(),
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        color: _getStateColor(),
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: AppSizes.spacingXS),
                    Text(
                      progress.message,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          
          const SizedBox(height: AppSizes.spacingXL),
          
          // 进度条
          Container(
            height: 10,
            decoration: BoxDecoration(
              color: _getStateColor().withOpacity(0.1),
              borderRadius: BorderRadius.circular(5),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: LinearProgressIndicator(
                value: progress.progress,
                minHeight: 10,
                backgroundColor: Colors.transparent,
                valueColor: AlwaysStoppedAnimation<Color>(_getStateColor()),
              ),
            ),
          ),
          
          const SizedBox(height: AppSizes.spacingXL),
          
          // 统计信息
          Row(
            children: [
              Expanded(
                child: StatBadge(
                  icon: Icons.sports_basketball,
                  label: '进球',
                  value: '${progress.goalsDetected}',
                  color: AppColors.successGreen,
                ),
              ),
              const SizedBox(width: AppSizes.spacingL),
              Expanded(
                child: StatBadge(
                  icon: Icons.movie,
                  label: '帧数',
                  value: '${progress.currentFrame}/${progress.totalFrames}',
                  color: AppColors.infoBlue,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
  
  Widget _buildStateIcon() {
    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            _getStateColor().withOpacity(0.2),
            _getStateColor().withOpacity(0.05),
          ],
        ),
        borderRadius: BorderRadius.circular(AppSizes.radiusL),
        border: Border.all(
          color: _getStateColor().withOpacity(0.3),
          width: 1.5,
        ),
      ),
      child: Icon(
        _getStateIcon(),
        size: 32,
        color: _getStateColor(),
      ),
    );
  }
  
  IconData _getStateIcon() {
    switch (progress.state) {
      case AnalysisState.loadingModel:
        return Icons.downloading;
      case AnalysisState.calibrating:
        return Icons.tune;
      case AnalysisState.analyzing:
        return Icons.analytics;
      case AnalysisState.generatingClips:
        return Icons.content_cut;
      case AnalysisState.completed:
        return Icons.check_circle;
      case AnalysisState.error:
        return Icons.error;
      default:
        return Icons.hourglass_empty;
    }
  }
  
  String _getStateTitle() {
    switch (progress.state) {
      case AnalysisState.loadingModel:
        return '加载模型';
      case AnalysisState.calibrating:
        return '校准中';
      case AnalysisState.analyzing:
        return '分析中';
      case AnalysisState.generatingClips:
        return '生成剪辑';
      case AnalysisState.completed:
        return '分析完成';
      case AnalysisState.error:
        return '分析失败';
      default:
        return '准备中';
    }
  }
  
  Color _getStateColor() {
    switch (progress.state) {
      case AnalysisState.loadingModel:
        return AppColors.infoBlue;
      case AnalysisState.calibrating:
        return AppColors.warningAmber;
      case AnalysisState.analyzing:
        return AppColors.primaryOrange;
      case AnalysisState.generatingClips:
        return AppColors.clipPurple;
      case AnalysisState.completed:
        return AppColors.successGreen;
      case AnalysisState.error:
        return AppColors.errorRed;
      default:
        return AppColors.textSecondary;
    }
  }
}

/// 日志视图
class _LogsView extends StatelessWidget {
  final List<String> logs;
  
  const _LogsView({required this.logs});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      margin: const EdgeInsets.all(AppSizes.spacingL),
      backgroundColor: AppColors.backgroundDark,
      child: ListView.builder(
        itemCount: logs.length,
        itemBuilder: (context, index) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(
              logs[index],
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
                color: AppColors.successGreen,
                fontSize: 11,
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
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.videocam_off,
              size: 64,
              color: AppColors.textHint,
            ),
            const SizedBox(height: AppSizes.spacingL),
            Text(
              '未检测到进球',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: AppSizes.spacingS),
            Text(
              '尝试选择包含篮球进球的视频',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: AppColors.textHint,
              ),
            ),
          ],
        ),
      );
    }
    
    return ListView.builder(
      padding: const EdgeInsets.all(AppSizes.spacingL),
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
    return AppCard(
      margin: const EdgeInsets.only(bottom: AppSizes.spacingM),
      onTap: () => _playClip(context, clip),
      child: Row(
        children: [
          // 序号徽章
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              gradient: AppColors.orangeGradient,
              borderRadius: BorderRadius.circular(AppSizes.radiusM),
            ),
            child: Center(
              child: Text(
                '${index + 1}',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          
          const SizedBox(width: AppSizes.spacingL),
          
          // 信息区域
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '进球 #${index + 1}',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: AppSizes.spacingXS),
                Row(
                  children: [
                    Icon(
                      Icons.access_time,
                      size: 14,
                      color: AppColors.textSecondary,
                    ),
                    const SizedBox(width: AppSizes.spacingXS),
                    Text(
                      '${clip.goalEvent.timestamp.toStringAsFixed(1)}s',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(width: AppSizes.spacingM),
                    Icon(
                      Icons.movie,
                      size: 14,
                      color: AppColors.textSecondary,
                    ),
                    const SizedBox(width: AppSizes.spacingXS),
                    Text(
                      '${clip.duration.toStringAsFixed(1)}s',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          
          // 操作按钮
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIconButton(
                icon: Icons.play_circle_fill,
                onPressed: () => _playClip(context, clip),
                tooltip: '播放',
                iconColor: AppColors.primaryOrange,
              ),
              const SizedBox(width: AppSizes.spacingS),
              AppIconButton(
                icon: Icons.share,
                onPressed: () => _shareClip(clip),
                tooltip: '分享',
                iconColor: AppColors.textSecondary,
              ),
            ],
          ),
        ],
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
        backgroundColor: AppColors.backgroundDark,
        foregroundColor: Colors.white,
        actions: [
          // 分享按钮
          AppIconButton(
            icon: Icons.share,
            onPressed: _shareVideo,
            tooltip: '分享',
            backgroundColor: Colors.white.withOpacity(0.1),
            iconColor: Colors.white,
          ),
          // 保存到相册按钮
          AppIconButton(
            icon: _isSaving 
                ? Icons.hourglass_empty
                : Icons.download,
            onPressed: _isSaving ? null : _saveToGallery,
            tooltip: '保存到相册',
            backgroundColor: Colors.white.withOpacity(0.1),
            iconColor: Colors.white,
          ),
          const SizedBox(width: AppSizes.spacingM),
        ],
      ),
      backgroundColor: AppColors.backgroundDark,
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
                  : const AppCircularProgress(
                      color: AppColors.primaryOrange,
                      size: 60,
                    ),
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
      color: AppColors.backgroundDark.withOpacity(0.9),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSizes.spacingL,
        vertical: AppSizes.spacingM,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 进度条
          VideoProgressIndicator(
            _controller,
            allowScrubbing: true,
            colors: const VideoProgressColors(
              playedColor: AppColors.primaryOrange,
              bufferedColor: AppColors.textSecondary,
              backgroundColor: Colors.white24,
            ),
          ),
          
          const SizedBox(height: AppSizes.spacingM),
          
          // 控制按钮
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // 后退5秒
              AppIconButton(
                icon: Icons.replay_5,
                onPressed: () {
                  final position = _controller.value.position;
                  _controller.seekTo(position - const Duration(seconds: 5));
                },
                backgroundColor: Colors.white.withOpacity(0.1),
                iconColor: Colors.white,
              ),
              
              const SizedBox(width: AppSizes.spacingL),
              
              // 播放/暂停
              Container(
                decoration: BoxDecoration(
                  color: AppColors.primaryOrange,
                  borderRadius: BorderRadius.circular(AppSizes.radiusXL),
                ),
                child: IconButton(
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
              ),
              
              const SizedBox(width: AppSizes.spacingL),
              
              // 前进5秒
              AppIconButton(
                icon: Icons.forward_5,
                onPressed: () {
                  final position = _controller.value.position;
                  _controller.seekTo(position + const Duration(seconds: 5));
                },
                backgroundColor: Colors.white.withOpacity(0.1),
                iconColor: Colors.white,
              ),
            ],
          ),
          
          // 时间显示
          Padding(
            padding: const EdgeInsets.only(top: AppSizes.spacingM),
            child: Text(
              '${_formatDuration(_controller.value.position)} / ${_formatDuration(_controller.value.duration)}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Colors.white70,
              ),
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
        padding: const EdgeInsets.all(AppSizes.spacingXL),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(AppSizes.spacingL),
              decoration: BoxDecoration(
                color: AppColors.errorRed.withOpacity(0.1),
                borderRadius: BorderRadius.circular(AppSizes.radiusXL),
              ),
              child: const Icon(
                Icons.error_outline,
                size: 64,
                color: AppColors.errorRed,
              ),
            ),
            
            const SizedBox(height: AppSizes.spacingL),
            
            Text(
              '分析失败',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: AppColors.errorRed,
              ),
            ),
            
            const SizedBox(height: AppSizes.spacingM),
            
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
            
            const SizedBox(height: AppSizes.spacingXL),
            
            AppButton(
              text: '返回',
              onPressed: () => Navigator.pop(context),
              icon: Icons.arrow_back,
            ),
          ],
        ),
      ),
    );
  }
}
