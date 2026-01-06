/// 主界面 - 首页
/// 提供视频选择和分析入口
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:photo_manager/photo_manager.dart';
import 'processing_view.dart';
import 'settings_view.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/common/app_card.dart';
import '../widgets/common/app_button.dart';

class HomeView extends StatelessWidget {
  const HomeView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        systemOverlayStyle: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.dark,
        ),
        actions: [
          AppIconButton(
            icon: Icons.settings_outlined,
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const SettingsView(),
                ),
              );
            },
            tooltip: '设置',
          ),
          const SizedBox(width: AppSizes.spacingM),
        ],
      ),
      extendBodyBehindAppBar: true,
      body: Container(
        decoration: const BoxDecoration(
          gradient: AppColors.backgroundGradient,
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(AppSizes.spacingM),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header
                const _HeaderSection(),
                
                const SizedBox(height: AppSizes.spacingL),
                
                // Hero Card - 开始分析
                HeroCard(
                  title: '开始分析',
                  subtitle: '选择篮球视频，AI 自动检测进球精彩瞬间',
                  icon: Icons.sports_basketball,
                  onTap: () => _selectVideo(context),
                ),
                
                const SizedBox(height: AppSizes.spacingL),
                
                // 功能介绍标题
                Row(
                  children: [
                    Container(
                      width: 3,
                      height: 18,
                      decoration: BoxDecoration(
                        color: AppColors.primaryOrange,
                        borderRadius: BorderRadius.circular(1.5),
                      ),
                    ),
                    const SizedBox(width: AppSizes.spacingS),
                    Text(
                      '功能特点',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ],
                ),
                
                const SizedBox(height: AppSizes.spacingM),
                
                // 功能卡片列表
                Expanded(
                  child: ListView(
                    children: const [
                      FeatureCard(
                        icon: Icons.auto_awesome,
                        title: 'AI 智能检测',
                        description: '基于 YOLO 深度学习模型，自动识别篮球和篮筐',
                        iconColor: AppColors.primaryOrange,
                      ),
                      FeatureCard(
                        icon: Icons.sports_score,
                        title: '进球判定',
                        description: '轨迹分析算法，精准判断进球瞬间',
                        iconColor: AppColors.successGreen,
                      ),
                      FeatureCard(
                        icon: Icons.content_cut,
                        title: '自动剪辑',
                        description: '进球前4秒+后2秒，自动生成精彩片段',
                        iconColor: AppColors.clipPurple,
                      ),
                      FeatureCard(
                        icon: Icons.devices,
                        title: '跨平台支持',
                        description: 'iOS 和 Android 双平台运行',
                        iconColor: AppColors.infoBlue,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
  
  /// 选择视频
  Future<void> _selectVideo(BuildContext context) async {
    try {
      debugPrint('🎬 开始选择视频...');
      
      // 请求权限
      debugPrint('📋 请求相册权限...');
      final permission = await PhotoManager.requestPermissionExtend();
      debugPrint('📋 权限结果: ${permission.isAuth}');
      
      if (!permission.isAuth) {
        debugPrint('❌ 权限被拒绝');
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('需要相册权限'),
              backgroundColor: Colors.red,
            ),
          );
        }
        return;
      }
      
      // 显示加载提示
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('正在打开相册...'),
            duration: Duration(seconds: 1),
          ),
        );
      }
      
      // 使用 ImagePicker
      debugPrint('📸 调用 ImagePicker.pickVideo()...');
      final picker = ImagePicker();
      final video = await picker.pickVideo(
        source: ImageSource.gallery,
      );
      debugPrint('📸 ImagePicker 返回: ${video?.path ?? "null"}');
      
      if (video != null && context.mounted) {
        debugPrint('✅ 视频已选择: ${video.path}');
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ProcessingView(videoPath: video.path),
          ),
        );
      } else {
        debugPrint('⚠️ 未选择视频或 context 已销毁');
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('未选择视频'),
              duration: Duration(seconds: 2),
            ),
          );
        }
      }
    } catch (e, stackTrace) {
      debugPrint('❌ 选择视频错误: $e');
      debugPrint('堆栈: $stackTrace');
      
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('选择视频失败: $e'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    }
  }
}

/// 头部区域
class _HeaderSection extends StatelessWidget {
  const _HeaderSection();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        // 应用图标 - 更有质感
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            gradient: AppColors.heroGradient,
            borderRadius: BorderRadius.circular(AppSizes.radiusM),
            boxShadow: [
              BoxShadow(
                color: AppColors.primaryOrange.withOpacity(0.3),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: const Icon(
            Icons.sports_basketball,
            color: Colors.white,
            size: 26,
          ),
        ),
        const SizedBox(width: AppSizes.spacingM),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'HIGHLIGHT',
                style: TextStyle(
                  fontFamily: 'FreckleFace',
                  fontSize: 26,
                  color: AppColors.textPrimary,
                  letterSpacing: 0.5,
                  height: 1.0,
                ),
              ),
              Text(
                'MOMENT',
                style: TextStyle(
                  fontFamily: 'FreckleFace',
                  fontSize: 26,
                  color: AppColors.primaryOrange,
                  letterSpacing: 0.5,
                  height: 1.0,
                ),
              ),
              const SizedBox(height: AppSizes.spacingXS),
              Text(
                '篮球进球 AI 检测',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: AppColors.textSecondary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}


