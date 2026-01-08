/// 分析结果视图组件
library;

import 'package:flutter/material.dart';
import '../../models/detection_models.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import 'clips_list_view.dart';
import 'logs_view.dart';

/// 结果视图
class ResultsView extends StatelessWidget {
  final List<GoalEvent> goals;
  final List<VideoClip> clips;
  final List<String> logs;
  
  const ResultsView({
    super.key,
    required this.goals,
    required this.clips,
    required this.logs,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 500, // 固定高度，避免布局问题
      child: Column(
        children: [
          // 结果摘要卡片
          _buildResultSummary(context),
          
          const SizedBox(height: AppSizes.spacingL),
          
          // 内容区域
          Expanded(
            child: DefaultTabController(
              length: 2,
              child: Column(
                children: [
                  // 自定义 TabBar
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(AppSizes.radiusL),
                      boxShadow: AppColors.cardShadow,
                    ),
                    child: TabBar(
                      labelColor: AppColors.primaryOrange,
                      unselectedLabelColor: AppColors.textSecondary,
                      indicatorColor: AppColors.primaryOrange,
                      indicatorWeight: 3,
                      indicatorSize: TabBarIndicatorSize.label,
                      labelStyle: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                      unselectedLabelStyle: const TextStyle(
                        fontWeight: FontWeight.normal,
                        fontSize: 16,
                      ),
                      tabs: [
                        Tab(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.movie, size: 20),
                              const SizedBox(width: 8),
                              Text('剪辑 (${clips.length})'),
                            ],
                          ),
                        ),
                        Tab(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.terminal, size: 20),
                              const SizedBox(width: 8),
                              Text('日志 (${logs.length})'),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  
                  const SizedBox(height: AppSizes.spacingL),
                  
                  // TabBarView
                  Expanded(
                    child: TabBarView(
                      children: [
                        ClipsListView(clips: clips),
                        LogsView(logs: logs),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
  
  /// 构建结果摘要
  Widget _buildResultSummary(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSizes.spacingL),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.successGreen.withOpacity(0.1),
            AppColors.successGreen.withOpacity(0.05),
          ],
        ),
        borderRadius: BorderRadius.circular(AppSizes.radiusL),
        border: Border.all(
          color: AppColors.successGreen.withOpacity(0.2),
          width: 1,
        ),
      ),
      child: Row(
        children: [
          // 成功图标
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: AppColors.successGreen,
              borderRadius: BorderRadius.circular(30),
              boxShadow: [
                BoxShadow(
                  color: AppColors.successGreen.withOpacity(0.3),
                  blurRadius: 15,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: const Icon(
              Icons.check_circle,
              color: Colors.white,
              size: 30,
            ),
          ),
          
          const SizedBox(width: AppSizes.spacingL),
          
          // 结果信息
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '分析完成！',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    color: AppColors.successGreen,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: AppSizes.spacingXS),
                Text(
                  '检测到 ${goals.length} 个进球，',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: AppColors.textSecondary,
                    fontFamily: null, // 使用系统默认字体
                  ),
                ),
              ],
            ),
          ),
          
          // 统计数字
          // Column(
          //   children: [
          //     Text(
          //       '${clips.length}',
          //       style: Theme.of(context).textTheme.headlineMedium?.copyWith(
          //         color: AppColors.successGreen,
          //         fontWeight: FontWeight.bold,
          //       ),
          //     ),
          //     Text(
          //       '剪辑',
          //       style: Theme.of(context).textTheme.bodySmall?.copyWith(
          //         color: AppColors.textSecondary,
          //       ),
          //     ),
          //   ],
          // ),
        ],
      ),
    );
  }
}