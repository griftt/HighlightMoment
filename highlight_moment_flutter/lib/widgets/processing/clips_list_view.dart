/// 剪辑列表视图组件
library;

import 'package:flutter/material.dart';
import '../../models/detection_models.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import 'clip_card.dart';

/// 剪辑列表
class ClipsListView extends StatelessWidget {
  final List<VideoClip> clips;
  
  const ClipsListView({
    super.key,
    required this.clips,
  });

  @override
  Widget build(BuildContext context) {
    if (clips.isEmpty) {
      return Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(AppSizes.radiusL),
          boxShadow: AppColors.cardShadow,
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: AppColors.textHint.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(40),
                ),
                child: Icon(
                  Icons.videocam_off,
                  size: 40,
                  color: AppColors.textHint,
                ),
              ),
              const SizedBox(height: AppSizes.spacingL),
              Text(
                '未检测到进球',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: AppColors.textSecondary,
                  fontWeight: FontWeight.bold,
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
        ),
      );
    }
    
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppSizes.radiusL),
        boxShadow: AppColors.cardShadow,
      ),
      child: ListView.builder(
        padding: const EdgeInsets.all(AppSizes.spacingL),
        itemCount: clips.length,
        itemBuilder: (context, index) {
          final clip = clips[index];
          return ClipCard(clip: clip, index: index);
        },
      ),
    );
  }
}