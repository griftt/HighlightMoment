#!/usr/bin/env swift

// ==============================================================================
// HighlightMoment DMG 拖拽安装背景图生成脚本
//
// 设计目标：干净、克制、和 App 深色 UI 一致。
//   - 660x392 逻辑尺寸（= Finder 内容区，标题栏另算），2x 输出适配 Retina
//   - 顶部标题 + 版本号
//   - 中部主箭头，指向 Applications
//   - 底部一行安装提示 + 一行 Gatekeeper 放行提示
//   - 不画图标边框（Finder 自己会画图标和名字，避免两套视觉打架）
//
// 注意：尺寸等于 Finder 内容区高度，窗口 bounds 额外加 28pt 标题栏。
//
// 版本号必须由调用方传入，避免图片上的版本过期。
//
// Usage: swift generate_dmg_background.swift <version> <output.png>
//   version: 0.4.0 或 v0.4.0 均可（输出统一为 v0.4.0）
// ==============================================================================

import Cocoa
import CoreGraphics

// MARK: - 配色
enum Palette {
    static let orange = NSColor(srgbRed: 1.00, green: 0.63, blue: 0.24, alpha: 1)
    static let orangeDim = NSColor(srgbRed: 1.00, green: 0.63, blue: 0.24, alpha: 0.55)
    static let ink = NSColor(srgbRed: 0.96, green: 0.97, blue: 0.98, alpha: 1)
    static let dim = NSColor(srgbRed: 0.56, green: 0.60, blue: 0.66, alpha: 1)
    static let faint = NSColor(srgbRed: 0.56, green: 0.60, blue: 0.66, alpha: 0.42)
}

// MARK: - 参数
let cliArgs = Array(CommandLine.arguments.dropFirst())
guard cliArgs.count >= 2, !cliArgs[0].isEmpty, !cliArgs[1].isEmpty else {
    FileHandle.standardError.write(
        Data("用法: swift generate_dmg_background.swift <version> <output.png>\n".utf8)
    )
    exit(2)
}

let versionArg = cliArgs[0]
/// 统一存成不带前缀的版本号，绘制时再补 "v"
let version = versionArg.hasPrefix("v") ? String(versionArg.dropFirst()) : versionArg
let outputPath = cliArgs[1]

// MARK: - 画布
let W: CGFloat = 660
let H: CGFloat = 392
let SCALE: CGFloat = 2

/// 把「从顶部算的 y」换成 CG 的左下原点坐标
func ty(_ top: CGFloat) -> CGFloat { H - top }

// MARK: - 主流程
func render() -> CGImage? {
    let pxW = Int(W * SCALE), pxH = Int(H * SCALE)
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
            data: nil, width: pxW, height: pxH,
            bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else { return nil }

    ctx.scaleBy(x: SCALE, y: SCALE)
    ctx.setAllowsAntialiasing(true)
    ctx.interpolationQuality = .high

    // 文字走 AppKit 绘制，需要把当前上下文切到这个 CGContext
    let previous = NSGraphicsContext.current
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    defer { NSGraphicsContext.current = previous }

    drawBase(ctx)
    drawGlow(ctx)
    drawGrid(ctx)
    drawArrow(ctx)
    drawText()
    drawFooterLine(ctx)

    return ctx.makeImage()
}

// MARK: - 底色
func drawBase(_ ctx: CGContext) {
    let colors = [
        NSColor(srgbRed: 0.043, green: 0.051, blue: 0.071, alpha: 1).cgColor,
        NSColor(srgbRed: 0.071, green: 0.082, blue: 0.110, alpha: 1).cgColor,
        NSColor(srgbRed: 0.043, green: 0.051, blue: 0.071, alpha: 1).cgColor,
    ]
    let locs: [CGFloat] = [0, 0.52, 1]
    if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                          colors: colors as CFArray, locations: locs) {
        ctx.drawLinearGradient(g,
                               start: CGPoint(x: 0, y: H),
                               end: CGPoint(x: 0, y: 0),
                               options: [])
    }
}

// MARK: - 光晕
func drawGlow(_ ctx: CGContext) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)

    // 左上橙色
    let o1 = Palette.orange.withAlphaComponent(0.13).cgColor
    let o2 = Palette.orange.withAlphaComponent(0.0).cgColor
    if let g = CGGradient(colorsSpace: space, colors: [o1, o2] as CFArray, locations: [0, 1]) {
        ctx.drawRadialGradient(g,
                               startCenter: CGPoint(x: W * 0.16, y: ty(60)),
                               startRadius: 0,
                               endCenter: CGPoint(x: W * 0.16, y: ty(60)),
                               endRadius: 300,
                               options: [])
    }

    // 右下冷色
    let b1 = NSColor(srgbRed: 0.35, green: 0.66, blue: 1.0, alpha: 0.09).cgColor
    let b2 = NSColor(srgbRed: 0.35, green: 0.66, blue: 1.0, alpha: 0.0).cgColor
    if let g = CGGradient(colorsSpace: space, colors: [b1, b2] as CFArray, locations: [0, 1]) {
        ctx.drawRadialGradient(g,
                               startCenter: CGPoint(x: W * 0.88, y: ty(360)),
                               startRadius: 0,
                               endCenter: CGPoint(x: W * 0.88, y: ty(360)),
                               endRadius: 280,
                               options: [])
    }
}

// MARK: - 网格
func drawGrid(_ ctx: CGContext) {
    ctx.saveGState()
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.028).cgColor)
    ctx.setLineWidth(0.5)
    let step: CGFloat = 40
    var x: CGFloat = 0
    while x <= W { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: H)); x += step }
    var y: CGFloat = 0
    while y <= H { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: W, y: y)); y += step }
    ctx.strokePath()
    ctx.restoreGState()
}

// MARK: - 主箭头
func drawArrow(_ ctx: CGContext) {
    let y = ty(200)
    let x0: CGFloat = 252
    let x1: CGFloat = 396
    let thickness: CGFloat = 3
    let headW: CGFloat = 17
    let headH: CGFloat = 26

    let color = Palette.orange.withAlphaComponent(0.92).cgColor

    // 杆：两端圆头
    ctx.saveGState()
    ctx.setStrokeColor(color)
    ctx.setLineWidth(thickness)
    ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: x0, y: y))
    ctx.addLine(to: CGPoint(x: x1 - headW * 0.55, y: y))
    ctx.strokePath()
    ctx.restoreGState()

    // 箭头
    ctx.saveGState()
    ctx.setFillColor(color)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: x1, y: y))
    ctx.addLine(to: CGPoint(x: x1 - headW, y: y + headH / 2))
    ctx.addLine(to: CGPoint(x: x1 - headW * 0.62, y: y))
    ctx.addLine(to: CGPoint(x: x1 - headW, y: y - headH / 2))
    ctx.closePath()
    ctx.fillPath()
    ctx.restoreGState()

    // 箭头柔光
    ctx.saveGState()
    let space = CGColorSpace(name: CGColorSpace.sRGB)
    let g1 = Palette.orange.withAlphaComponent(0.22).cgColor
    let g2 = Palette.orange.withAlphaComponent(0.0).cgColor
    if let g = CGGradient(colorsSpace: space, colors: [g1, g2] as CFArray, locations: [0, 1]) {
        ctx.drawRadialGradient(g,
                               startCenter: CGPoint(x: x1 - headW, y: y),
                               startRadius: 0,
                               endCenter: CGPoint(x: x1 - headW, y: y),
                               endRadius: 70,
                               options: [])
    }
    ctx.restoreGState()
}

// MARK: - 文字
func drawText() {
    // 标题
    let title = "HighlightMoment"
    let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 25, weight: .bold),
        .foregroundColor: Palette.ink,
        .kern: 0.6,
    ]
    let tSize = title.size(withAttributes: titleAttrs)
    title.draw(at: NSPoint(x: (W - tSize.width) / 2, y: ty(62)), withAttributes: titleAttrs)

    // 副标题
    let sub = "AI 篮球高光剪辑  ·  v\(version)"
    let subAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
        .foregroundColor: Palette.orangeDim,
        .kern: 0.4,
    ]
    let sSize = sub.size(withAttributes: subAttrs)
    sub.draw(at: NSPoint(x: (W - sSize.width) / 2, y: ty(85)), withAttributes: subAttrs)

    // 底部提示
    drawCentered("首次打开若提示「无法验证开发者」", centerX: W / 2, topY: 338,
                 size: 11, color: Palette.faint, weight: .regular)
    drawCentered("系统设置 → 隐私与安全性 → 仍要打开", centerX: W / 2, topY: 358,
                 size: 11, color: Palette.orange.withAlphaComponent(0.62), weight: .medium)
}

func drawCentered(_ text: String, centerX: CGFloat, topY: CGFloat, size: CGFloat,
                  color: NSColor, weight: NSFont.Weight) {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: color,
    ]
    let s = text.size(withAttributes: attrs)
    text.draw(at: NSPoint(x: centerX - s.width / 2, y: ty(topY)), withAttributes: attrs)
}

// MARK: - 底部装饰线
func drawFooterLine(_ ctx: CGContext) {
    let y: CGFloat = 8
    let space = CGColorSpace(name: CGColorSpace.sRGB)
    let colors = [
        Palette.orange.withAlphaComponent(0).cgColor,
        Palette.orange.withAlphaComponent(0.45).cgColor,
        NSColor(srgbRed: 0.35, green: 0.66, blue: 1.0, alpha: 0.45).cgColor,
        NSColor(srgbRed: 0.35, green: 0.66, blue: 1.0, alpha: 0).cgColor,
    ]
    guard let g = CGGradient(colorsSpace: space, colors: colors as CFArray,
                             locations: [0, 0.4, 0.6, 1]) else { return }
    ctx.saveGState()
    ctx.clip(to: CGRect(x: 48, y: y, width: W - 96, height: 1))
    ctx.drawLinearGradient(g, start: CGPoint(x: 48, y: y), end: CGPoint(x: W - 48, y: y), options: [])
    ctx.restoreGState()
}

// MARK: - 保存
func savePNG(_ image: CGImage, to path: String) -> Bool {
    let rep = NSBitmapImageRep(cgImage: image)
    rep.size = NSSize(width: W, height: H)   // 逻辑尺寸，Retina 靠像素密度
    guard let data = rep.representation(using: .png, properties: [:]) else { return false }
    return (try? data.write(to: URL(fileURLWithPath: path))) != nil
}

// MARK: - 入口
print("🎨 生成 DMG 安装背景（v\(version)）...")
print("📐 逻辑 \(Int(W))x\(Int(H))  @\(Int(SCALE))x → \(Int(W * SCALE))x\(Int(H * SCALE)) px")

guard let cg = render() else {
    print("❌ 渲染失败")
    exit(1)
}

guard savePNG(cg, to: outputPath) else {
    print("❌ 写入失败: \(outputPath)")
    exit(1)
}

print("✅ 已输出 \(outputPath)")
