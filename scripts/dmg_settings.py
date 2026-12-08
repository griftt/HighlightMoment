# ==============================================================================
# dmgbuild settings · HighlightMoment 安装窗口
#
# 由 scripts/build_dmg.sh 调用，不直接用 Finder / AppleScript，
# 因此在没有 Finder 自动化权限的环境里也能生成背景和图标布局。
#
#   python3 -m dmgbuild -s scripts/dmg_settings.py \
#     -D app=/path/to/HighlightMoment.app \
#     -D background=/path/to/background.png \
#     -D manual_install=/path/to/manual_install.sh \
#     -D volume_name="HighlightMoment Installer" \
#     "HighlightMoment Installer" out.dmg
# ==============================================================================

import os

# --- 必填输入 ---
app = defines.get("app", "")
if not app:
    raise ValueError("缺少 -D app=<HighlightMoment.app 路径>")
app = os.path.abspath(app)
if not os.path.isdir(app):
    raise ValueError(f"App 不存在: {app}")

background = defines.get("background", "")
if not background:
    raise ValueError("缺少 -D background=<安装页背景图路径>")
background = os.path.abspath(background)
if not os.path.isfile(background):
    raise ValueError(f"背景图不存在: {background}")

app_name = os.path.basename(app.rstrip("/"))

# --- 安装内容 ---
files = [app]
hide = []

# 命令行兜底安装脚本：放进镜像但隐藏，避免出现在安装窗口里
manual_install = defines.get("manual_install", "")
if manual_install:
    manual_install = os.path.abspath(manual_install)
    if os.path.isfile(manual_install):
        files.append((manual_install, "manual_install.sh"))
        hide.append("manual_install.sh")

symlinks = {"Applications": "/Applications"}

# --- 窗口布局（与 generate_dmg_background.swift 的 660x392 画布对齐）---
window_rect = ((100, 100), (660, 420))  # 含 28pt 标题栏
icon_size = 128
icon_locations = {
    app_name: (170, 200),
    "Applications": (490, 200),
}

# --- Finder 视图 ---
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False

# --- 镜像格式 ---
format = "UDZO"
filesystem = "HFS+"
