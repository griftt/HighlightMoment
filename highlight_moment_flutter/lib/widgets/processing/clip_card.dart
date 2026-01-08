/// 剪辑卡片组件
library;

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../../models/detection_models.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import 'video_player_view.dart';

/// 剪辑卡片
class ClipCard extends StatelessWidget {
  final VideoClip clip;
  final int index;
  
  const ClipCard({
    super.key,
    required this.clip,
    required this.index,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppSizes.spacingM),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppSizes.radiusL),
        border: Border.all(
          color: AppColors.primaryOrange.withOpacity(0.1),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppSizes.radiusL),
          onTap: () => _playClip(context, clip),
          child: Padding(
            padding: const EdgeInsets.all(AppSizes.spacingL),
            child: IntrinsicHeight( // 添加 IntrinsicHeight 确保高度一致
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 视频缩略图占位符和序号
                  Container(
                    width: 70,
                    height: 55,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          AppColors.primaryOrange.withOpacity(0.8),
                          AppColors.primaryOrange,
                        ],
                      ),
                      borderRadius: BorderRadius.circular(AppSizes.radiusM),
                    ),
                    child: Stack(
                      children: [
                        // 播放图标背景
                        Center(
                          child: Icon(
                            Icons.play_arrow,
                            color: Colors.white.withOpacity(0.3),
                            size: 26,
                          ),
                        ),
                        // 序号标签
                        Positioned(
                          top: 3,
                          right: 3,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.6),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '#${index + 1}',
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: Colors.white,
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  
                  const SizedBox(width: AppSizes.spacingL),
                  
                  // 信息区域 - 使用 Flexible 而不是 Expanded
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min, // 添加这个属性
                      children: [
                        // 标题
                        Text(
                          '进球精彩瞬间 ${index + 1}',
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: AppColors.textPrimary,
                            fontFamily: null,
                          ),
                          maxLines: 1, // 限制标题为单行
                          overflow: TextOverflow.ellipsis, // 超出时显示省略号
                        ),
                        
                        const SizedBox(height: AppSizes.spacingXS),
                        
                        // 时间信息 - 使用 Wrap 防止溢出
                        Wrap(
                          spacing: AppSizes.spacingS,
                          runSpacing: AppSizes.spacingXS,
                          children: [
                            _buildInfoChip(
                              icon: Icons.schedule,
                              label: '${clip.goalEvent.timestamp.toStringAsFixed(1)}s',
                              color: AppColors.infoBlue,
                            ),
                            _buildInfoChip(
                              icon: Icons.timer,
                              label: '${clip.duration.toStringAsFixed(1)}s',
                              color: AppColors.successGreen,
                            ),
                          ],
                        ),
                        
                        const SizedBox(height: AppSizes.spacingM),
                        
                        // 操作按钮 - 使用 Wrap 防止溢出
                        Wrap(
                          spacing: AppSizes.spacingM,
                          runSpacing: AppSizes.spacingS,
                          children: [
                            _buildActionButton(
                              icon: Icons.play_circle_fill,
                              label: '播放',
                              color: AppColors.primaryOrange,
                              onPressed: () => _playClip(context, clip),
                            ),
                            _buildActionButton(
                              icon: Icons.share,
                              label: '分享',
                              color: AppColors.textSecondary,
                              onPressed: () => _shareClip(clip),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
  
  /// 构建信息标签
  Widget _buildInfoChip({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 8, // 减少内边距
        vertical: 4,
      ),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 12,
            color: color,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
  
  /// 构建操作按钮
  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onPressed,
  }) {
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: 12, // 减少内边距
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: color.withOpacity(0.2),
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: color,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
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
        builder: (_) => VideoPlayerView(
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