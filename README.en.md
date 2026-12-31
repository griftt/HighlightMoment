# HighlightMoment

[English](README.en.md) · [简体中文](README.md)

> Drop in a full basketball game. Get every made basket clipped, grouped by player, and ready to share—100% locally on your Mac.

**Runs offline on-device · Zero video uploads · Works with any camera · Native macOS (Apple Silicon)**

---

## Why HighlightMoment

After a pickup run or league game, everyone wants their highlights—nobody wants to scrub through an hour of footage at midnight.

Existing sports highlight systems lock you into pricey hardware or recurring cloud subscriptions and make you upload gigabytes of game film. **HighlightMoment** works with the phone or action camera you already own, runs locally on your Mac, and cuts every make automatically.

## What It Does

- **Any Camera, Fixed or Moving** — Works with iPhone, DJI Action, GoPro, or camcorders. Locks onto the rim automatically on tripod setups, tracks the rim frame-by-frame in Dynamic mode, or lets you mark the rim manually on angled courts.
- **Accurate Make Detection** — Two-stage rim-crossing + net-pass verification filters out bricks, rim-outs, and background balls. Optional **AI Verify (BYOK)** mode sends only short, muted cropped snippets for tough long-range court angles.
- **Fast Lossless Clipping** — Cuts each make with configurable lead/trail buffers (default 4s before / 2s after) without re-encoding, even for upside-down 180° mounted footage.
- **Auto Player Grouping** — Groups makes by scorer on-device (Person Cutout, Mask Tracking, or Light vs. Dark jerseys), or optionally via your own Gemini / OpenAI-compatible vision key.
- **Keyboard-First Review Desk** — Fly through every clip with shortcuts: `↑`/`↓` next/prev, `Space` play/pause, `1–9` assign player, `M` merge players, `X` exclude, `⌘Z` undo, `⌘E` merge & export.
- **Ready for Reels, TikTok & Shorts** — Export individual clips, a full game reel, or one highlight reel per player. Choose original landscape or **9:16 vertical** auto-centered on the hoop.
- **Private by Design** — No account required. No analytics. Your game footage never leaves your Mac unless you explicitly enable optional BYOK AI features.

## 4-Step Workflow

1. **Import Footage** — Drag in one or more `.mp4` / `.mov` files (multi-segment DJI clips merge cleanly and share rim calibration). Flip 180° if your camera was mounted upside down, or analyze a specific time range.
2. **Automatic Detection** — Calibrates the rim, tracks the ball, and clips every make in the background while a compact floating island tracks live progress.
3. **Quick Review & Grouping** — Review clips by game session, confirm or exclude borderline shots, and assign/merge players with number keys.
4. **Export & Share** — Export per clip, full game, or per player in landscape or hoop-centered 9:16 vertical.

## Real-World Speed (Apple Silicon)

| Footage | Resolution | Frames | Processing Time | Speed |
|---|---|---|---|---|
| 19 min game | 1080p | — | 4 min 19 s | **4.4× real-time** (86–134 FPS) |
| 74 min full game | 1080p | 87,339 | 13 min 13 s | **110 FPS** |
| 26 min side angle | 1080p | 39,418 | 4 min 28 s | **147 FPS** |
| 4K game footage | 4K | 9,405 | 3 min 03 s | **51 FPS** (decode-bound) |

A typical 1-hour 1080p game finishes in **~12–15 minutes** on Apple Silicon.

## Camera Tips for Best Results

- **Keep the full rim inside the frame.** A tripod or magnetic pole mount works best.
- **Fixed tripod** → use **Fixed** camera mode (fastest and most stable).
- **Handheld / panning** → switch to **Dynamic** camera mode.
- **Side or angled courts** → use manual rim marking in the import wizard.

## Requirements

- **macOS 15.0+** (Apple Silicon recommended)
- **Languages**: English and Simplified Chinese (follows system language automatically; switchable in Settings)

## AI Agent Skill (`cliphoop-cli`, Free via `skills.sh`)

Want to run basketball make detection, player grouping, and highlight clipping directly from **Claude Code, Cursor, Codex, or Antigravity** on macOS (Apple Silicon) or Windows (x64)? Install the standalone Rust CLI skill for free:

```bash
npx skills add griftt/HighlightMoment --skill cliphoop-cli
```

Then follow [skills/cliphoop-cli/INSTALL.md](skills/cliphoop-cli/INSTALL.md) to download the standalone `cliphoop` binary from GitHub Releases (`releases/latest/download/`) and fetch the 5 FP16 ONNX models via `cliphoop models download --json`.

## Privacy & Legal

- [Privacy Policy](docs/overseas/privacy-policy.md)
- [Terms of Service & Refund Policy](docs/overseas/terms-and-refund.md)
