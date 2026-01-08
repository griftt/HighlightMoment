/// 视频处理界面
/// 显示分析进度和结果
library;

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/detection_models.dart';
import '../services/inference/inference.dart';
import '../services/goal_detection_service.dart';
import '../services/video_analysis_service.dart';
import '../services/performance_optimizer.dart';
import '../providers/settings_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/common/app_button.dart';
import '../widgets/processing/progress_section.dart';
import '../widgets/processing/results_view.dart';
import '../widgets/processing/logs_view.dart';
import '../widgets/processing/error_view.dart';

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
  late IInferenceService _inferenceService;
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
    // 优先使用预加载的推理服务，如果没有则创建新的
    final optimizer = PerformanceOptimizer.instance;
    final preloadedService = optimizer.preloadedService;
    
    if (preloadedService != null && optimizer.isPreloadedServiceValid) {
      _inferenceService = preloadedService;
      debugPrint('📱 使用预加载的推理服务: ${_inferenceService.accelerationDescription}');
      debugPrint('   模型已加载: ${_inferenceService.isModelLoaded}');
      debugPrint('   引擎已预热: ${_inferenceService.isWarmedUp}');
    } else {
      if (preloadedService != null) {
        debugPrint('⚠️ 预加载服务无效，重置状态');
        optimizer.resetPreloadState();
      }
      
      _inferenceService = InferenceServiceFactory.create(
        preferNative: true,  // 优先使用原生加速
        inputSize: _config.inferenceSize,
      );
      debugPrint('📱 创建新的推理服务: ${_inferenceService.accelerationDescription}');
    }
    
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
    
    // 重要修复：不要释放预加载的推理服务
    // 只释放其他资源，保留推理服务供后续使用
    final preloadedService = PerformanceOptimizer.instance.preloadedService;
    if (_inferenceService == preloadedService) {
      // 如果使用的是预加载服务，不要释放它
      debugPrint('📱 保留预加载的推理服务，不进行释放');
      
      // 只释放其他组件
      _goalDetectionService.dispose();
      _videoAnalysisService.disposeExceptInference();
    } else {
      // 如果使用的是新创建的服务，正常释放
      debugPrint('📱 释放新创建的推理服务');
      _videoAnalysisService.dispose();
    }
    
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('视频分析'),
        actions: [
          if (_progress.state == AnalysisState.analyzing ||
              _progress.state == AnalysisState.calibrating ||
              _progress.state == AnalysisState.extractingFrames ||
              _progress.state == AnalysisState.loadingModel ||
              _progress.state == AnalysisState.warmingUpEngine)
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
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSizes.spacingL),
          child: Column(
            children: [
              // 进度区域
              RepaintBoundary(
                child: ProgressSection(progress: _progress),
              ),
              
              const SizedBox(height: AppSizes.spacingL),
              
              // 内容区域（如果需要显示日志等）
              if (_progress.state == AnalysisState.completed || _progress.state == AnalysisState.error)
                _buildContent(),
            ],
          ),
        ),
      ),
    );
  }
  
  Widget _buildContent() {
    if (_errorMessage != null) {
      return ErrorView(message: _errorMessage!);
    }
    
    switch (_progress.state) {
      case AnalysisState.completed:
        return ResultsView(
          goals: _goals,
          clips: _clips,
          logs: _logs,
        );
      default:
        return LogsView(logs: _logs);
    }
  }
}


