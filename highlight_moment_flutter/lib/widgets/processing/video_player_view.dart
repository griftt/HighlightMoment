/// 视频播放器视图组件
library;

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:share_plus/share_plus.dart';
import 'package:photo_manager/photo_manager.dart';
import '../../models/detection_models.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/app_button.dart';
import '../../widgets/common/app_progress.dart';

/// 视频播放器（增强版：支持保存到相册）
class VideoPlayerView extends StatefulWidget {
  final String videoPath;
  final GoalEvent goalEvent;
  
  const VideoPlayerView({
    super.key,
    required this.videoPath,
    required this.goalEvent,
  });

  @override
  State<VideoPlayerView> createState() => _VideoPlayerViewState();
}

class _VideoPlayerViewState extends State<VideoPlayerView> {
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