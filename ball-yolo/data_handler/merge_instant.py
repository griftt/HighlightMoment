# -*- coding: utf-8 -*-
import os
import subprocess

# ==================== ⚙️ 配置区域 ====================

# 1. 📂 输入文件夹列表 (支持多个，按顺序合并)
# 格式：[ "文件夹A", "文件夹B", "文件夹C" ]
# 可用环境变量覆盖：HM_CLIP_FOLDERS（用英文逗号分隔多个文件夹）/ HM_OUTPUT_FILE
_env_folders = os.environ.get("HM_CLIP_FOLDERS")
INPUT_FOLDERS = (
    [f.strip() for f in _env_folders.split(",") if f.strip()]
    if _env_folders
    else [
        # "./outputs/auto_mps_clips_1126_rotated1",
        # "./outputs/auto_mps_clips_batch_01",  # 举例：第二个文件夹
        #  "/Users/grifftwu/Documents/HighlightClips/04",
        #  "/Users/grifftwu/Documents/HighlightClips/03",
         "/Users/grifftwu/Documents/HighlightClips/02",
         "/Users/grifftwu/Documents/HighlightClips/01",
        # "outputs"
    ]
)

# 2. 💾 输出文件
OUTPUT_FILE = os.environ.get("HM_OUTPUT_FILE", "./runs/output/032501.mp4")

# 3. 🎬 输出分辨率设置
# 可选值: "original" (原始画质), "1080p" (1920x1080), "2k" (2560x1440)
# 注意: 选择非原始画质会触发重新编码，合并速度会变慢
# RESOLUTION = "original"
RESOLUTION = "original"

# 4. 🎞️ 视频编码质量 (仅当 RESOLUTION 非 "original" 时生效)
# 可选值: "fast" (快速编码，文件较大), "balanced" (平衡), "quality" (高质量，编码慢)
ENCODING_PRESET = "quality"

# ====================================================

# 分辨率映射表
RESOLUTION_MAP = {
    "original": None,
    "1080p": (1920, 1080),
    "2k": (2560, 1440)
}

# 编码预设映射表 (x264 preset)
PRESET_MAP = {
    "fast": "veryfast",
    "balanced": "medium",
    "quality": "slow"
}

def instant_merge_multi():
    # 1. 准备合并列表文件
    list_txt_path = "temp_merge_list.txt"
    total_files_count = 0
    
    # 用于收集所有有效的视频路径
    valid_video_paths = []

    print(f"🚀 开始扫描 {len(INPUT_FOLDERS)} 个文件夹...")

    # 2. 遍历每个文件夹
    for folder in INPUT_FOLDERS:
        # 清理路径字符串可能多余的空格
        folder = folder.strip()
        
        if not os.path.exists(folder):
            print(f"⚠️ 跳过不存在的文件夹: {folder}")
            continue


        # 获取该文件夹下的 MP4
        files = [f for f in os.listdir(folder) if f.endswith(".mp4") and not f.startswith(".")]
        
        # 排序：保证该文件夹内的视频是按 goal_001, goal_002 顺序播放的
        files.sort()
        
        if not files:
            print(f"⚠️ 文件夹为空: {folder}")
            continue
            
        print(f"📂 [{folder}] -> 找到 {len(files)} 个视频")
        
        # 将完整路径加入列表
        for filename in files:
            abs_path = os.path.abspath(os.path.join(folder, filename))
            valid_video_paths.append(abs_path)

    # 3. 检查是否有文件
    total_files_count = len(valid_video_paths)
    if total_files_count == 0:
        print("❌ 没有找到任何 MP4 视频，终止合并。")
        return

    print(f"📊 总计待合并视频: {total_files_count} 个")

    # 4. 写入 FFmpeg 列表文件
    with open(list_txt_path, "w", encoding="utf-8") as f:
        for video_path in valid_video_paths:
            # 格式: file '/path/to/video.mp4'
            f.write(f"file '{video_path}'\n")

    # 5. 构建 FFmpeg 命令
    # -safe 0 : 允许读取任意路径（这是读取多文件夹的关键）
    cmd = [
        "ffmpeg", "-y", "-nostdin",
        "-f", "concat",
        "-safe", "0",
        "-i", list_txt_path,
    ]

    # 根据分辨率设置决定编码方式
    target_resolution = RESOLUTION_MAP.get(RESOLUTION, None)
    
    if target_resolution is None:
        # 原始画质：使用流拷贝（极速）
        cmd.extend(["-c", "copy"])
        print("� 使用原始画质（流拷贝模式）")
    else:
        # 指定分辨率：需要重新编码
        width, height = target_resolution
        preset = PRESET_MAP.get(ENCODING_PRESET, "medium")
        
        cmd.extend([
            "-vf", f"scale={width}:{height}:force_original_aspect_ratio=decrease,pad={width}:{height}:(ow-iw)/2:(oh-ih)/2",
            "-c:v", "libx264",
            "-preset", preset,
            "-crf", "23",
            "-c:a", "aac",
            "-b:a", "192k"
        ])
        print(f"📺 目标分辨率: {width}x{height} ({RESOLUTION})")
        print(f"🎞️ 编码预设: {preset} (模式: {ENCODING_PRESET})")
        print("⚠️  正在重新编码，这可能需要一些时间...")

    cmd.extend(["-loglevel", "error", OUTPUT_FILE])

    try:
        subprocess.run(cmd, check=True)
        print(f"\n✅ 合并完成！\n💾 文件保存为: {os.path.abspath(OUTPUT_FILE)}")
        
        # 清理临时列表
        if os.path.exists(list_txt_path):
            os.remove(list_txt_path)
        
        # 自动打开
        subprocess.run(["open", OUTPUT_FILE])
        
    except Exception as e:
        print(f"❌ 合并失败: {e}")

if __name__ == "__main__":
    instant_merge_multi()