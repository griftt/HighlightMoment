/// 开屏页
/// 应用启动时显示的欢迎页面，同时预加载AI模型
library;

import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../services/performance_optimizer.dart';
import '../models/detection_models.dart';
import '../widgets/common/bouncing_text.dart';
import '../widgets/common/loading_animation.dart';
import 'home_view.dart';

class SplashView extends StatefulWidget {
  const SplashView({super.key});

  @override
  State<SplashView> createState() => _SplashViewState();
}

class _SplashViewState extends State<SplashView> with TickerProviderStateMixin {
  late AnimationController _logoController;
  late AnimationController _textController;
  late AnimationController _progressController;
  late AnimationController _bounceController;
  
  late Animation<double> _logoScale;
  late Animation<double> _logoOpacity;
  late Animation<double> _textOpacity;
  late Animation<Offset> _textSlide;
  late Animation<double> _progressValue;
  
  String _loadingMessage = '正在初始化...';
  double _actualProgress = 0.0;
  bool _preloadCompleted = false;
  
  @override
  void initState() {
    super.initState();
    _initAnimations();
    _startSplashSequence();
    _startModelPreloading();
  }
  
  void _initAnimations() {
    // Logo 动画
    _logoController = AnimationController(
      duration: const Duration(milliseconds: 800),
      vsync: this,
    );
    
    _logoScale = Tween<double>(begin: 0.5, end: 1.0).animate(
      CurvedAnimation(parent: _logoController, curve: Curves.elasticOut),
    );
    
    _logoOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _logoController, curve: Curves.easeOut),
    );
    
    // 文字动画
    _textController = AnimationController(
      duration: const Duration(milliseconds: 600),
      vsync: this,
    );
    
    _textOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _textController, curve: Curves.easeOut),
    );
    
    _textSlide = Tween<Offset>(
      begin: const Offset(0, 0.3),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _textController, curve: Curves.easeOut));
    
    // 进度条动画
    _progressController = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    );
    
    _progressValue = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _progressController, curve: Curves.easeInOut),
    );
    
    // 跳动动画控制器
    _bounceController = AnimationController(
      duration: const Duration(milliseconds: 2000),
      vsync: this,
    );
  }
  
  Future<void> _startSplashSequence() async {
    // 延迟启动动画
    await Future.delayed(const Duration(milliseconds: 200));
    
    // Logo 动画
    _logoController.forward();
    
    await Future.delayed(const Duration(milliseconds: 400));
    
    // 文字动画
    _textController.forward();
    
    // 开始跳动动画
    _bounceController.repeat();
    
    await Future.delayed(const Duration(milliseconds: 300));
    
    // 进度条动画（但实际进度由预加载控制）
    _progressController.forward();
  }
  
  /// 开始模型预加载
  Future<void> _startModelPreloading() async {
    try {
      // 监听预加载进度
      PerformanceOptimizer.instance.progressStream.listen((progress) {
        if (mounted) {
          setState(() {
            _actualProgress = progress.progress;
            _loadingMessage = progress.message;
          });
        }
        
        // 预加载完成后等待一下再跳转
        if (progress.state == PreloadState.completed) {
          _preloadCompleted = true;
          Future.delayed(const Duration(milliseconds: 800), () {
            if (mounted) {
              _navigateToHome();
            }
          });
        }
      });
      
      // 开始预加载
      await PerformanceOptimizer.instance.preloadModel(
        config: const DetectorConfig(),
      );
      
    } catch (e) {
      debugPrint('预加载失败: $e');
      // 即使预加载失败也要跳转，避免卡在启动页
      if (mounted) {
        setState(() {
          _loadingMessage = '初始化完成';
          _actualProgress = 1.0;
        });
        
        Future.delayed(const Duration(milliseconds: 1000), () {
          if (mounted) {
            _navigateToHome();
          }
        });
      }
    }
  }
  
  /// 跳转到主页
  void _navigateToHome() {
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) => const HomeView(),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(opacity: animation, child: child);
        },
        transitionDuration: const Duration(milliseconds: 500),
      ),
    );
  }
  
  @override
  void dispose() {
    _logoController.dispose();
    _textController.dispose();
    _progressController.dispose();
    _bounceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
      ),
      child: Scaffold(
        body: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFF1A1A2E),
                Color(0xFF16213E),
                Color(0xFF0F0F1A),
              ],
            ),
          ),
          child: Stack(
            children: [
              // 背景装饰
              _buildBackgroundDecoration(),
              
              // 主内容
              SafeArea(
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Spacer(flex: 2),
                      
                      // Logo
                      _buildLogo(),
                      
                      const SizedBox(height: AppSizes.spacingXL),
                      
                      // 应用名称
                      _buildAppName(),
                      
                      const SizedBox(height: AppSizes.spacingS),
                      
                      // 副标题
                      _buildSubtitle(),
                      
                      const Spacer(flex: 2),
                      
                      // 进度条
                      _buildProgressBar(),
                      
                      const SizedBox(height: AppSizes.spacingM),
                      
                      // 加载提示
                      _buildLoadingText(),
                      
                      const Spacer(flex: 1),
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
  
  Widget _buildBackgroundDecoration() {
    return Stack(
      children: [
        // 顶部光晕
        Positioned(
          top: -100,
          right: -50,
          child: Container(
            width: 300,
            height: 300,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  AppColors.primaryOrange.withOpacity(0.15),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
        // 底部光晕
        Positioned(
          bottom: -150,
          left: -100,
          child: Container(
            width: 400,
            height: 400,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  AppColors.primaryDeepOrange.withOpacity(0.1),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
  
  Widget _buildLogo() {
    return AnimatedBuilder(
      animation: _logoController,
      builder: (context, child) {
        return Opacity(
          opacity: _logoOpacity.value,
          child: Transform.scale(
            scale: _logoScale.value,
            child: Container(
              width: 120,
              height: 120,
              decoration: BoxDecoration(
                gradient: AppColors.heroGradient,
                borderRadius: BorderRadius.circular(30),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primaryOrange.withOpacity(0.5),
                    blurRadius: 40,
                    offset: const Offset(0, 15),
                  ),
                ],
              ),
              child: const Icon(
                Icons.sports_basketball,
                color: Colors.white,
                size: 60,
              ),
            ),
          ),
        );
      },
    );
  }
  
  Widget _buildAppName() {
    return SlideTransition(
      position: _textSlide,
      child: FadeTransition(
        opacity: _textOpacity,
        child: MultiLineBouncingText(
          lines: [
            BouncingTextLine(
              text: 'HIGHLIGHT',
              color: Colors.white,
              fontSize: 36,
              fontFamily: 'FreckleFace',
              letterSpacing: 2,
              bounceHeight: 12,
            ),
            BouncingTextLine(
              text: 'MOMENT',
              color: AppColors.primaryOrange,
              fontSize: 36,
              fontFamily: 'FreckleFace',
              letterSpacing: 2,
              bounceHeight: 12,
            ),
          ],
          lineSpacing: 4,
        ),
      ),
    );
  }
  

  
  Widget _buildSubtitle() {
    return SlideTransition(
      position: _textSlide,
      child: FadeTransition(
        opacity: _textOpacity,
        child: Text(
          '篮球进球 AI 智能检测',
          style: TextStyle(
            fontSize: 16,
            color: Colors.white.withOpacity(0.7),
            letterSpacing: 1,
          ),
        ),
      ),
    );
  }
  
  Widget _buildProgressBar() {
    return AnimatedProgressBar(
      progress: _actualProgress,
      width: 200,
      height: 4,
      backgroundColor: Colors.white.withOpacity(0.1),
      progressColor: AppColors.primaryOrange,
      useGradient: true,
      enableGlow: true,
      borderRadius: 2,
    );
  }
  
  Widget _buildLoadingText() {
    final progress = (_actualProgress * 100).toInt();
    return Text(
      '$_loadingMessage $progress%',
      style: TextStyle(
        fontSize: 12,
        color: Colors.white.withOpacity(0.5),
        letterSpacing: 0.5,
      ),
    );
  }
}
