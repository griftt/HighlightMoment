#!/usr/bin/env swift

// ==============================================================================
// HighlightMoment DMG 拖拽安装背景图生成脚本
//
// 生成符合项目 UI 风格（深色基底 + 霓虹点亮 + 玻璃拟态层次）的 DMG 背景图
// 尺寸：600x320（匹配 DMG 窗口大小 600x320）
//
// Usage: swift generate_dmg_background.swift
// ==============================================================================

import Cocoa
import CoreGraphics

// MARK: - 配色方案（来自 Theme+Extensions.swift）
struct Colors {
    // 品牌主色
    static let brandOrange = NSColor(red: 0.99, green: 0.55, blue: 0.12, alpha: 1.0)
    static let brandRed = NSColor(red: 0.95, green: 0.24, blue: 0.2, alpha: 1.0)
    
    // 霓虹强调色
    static let neonBlue = NSColor(red: 0.2, green: 0.72, blue: 1.0, alpha: 1.0)
    static let neonPurple = NSColor(red: 0.62, green: 0.42, blue: 1.0, alpha: 1.0)
    static let neonGreen = NSColor(red: 0.32, green: 0.95, blue: 0.7, alpha: 1.0)
    
    // 背景色
    static let darkBg = NSColor(red: 0.03, green: 0.04, blue: 0.06, alpha: 1.0)
    static let panelBg = NSColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1.0)
    static let panelBgLight = NSColor(red: 0.12, green: 0.13, blue: 0.17, alpha: 1.0)
}

// MARK: - 图片尺寸配置
// DMG 窗口 bounds: {100, 100, 700, 420} → 宽600 高320
let imageWidth: CGFloat = 600
let imageHeight: CGFloat = 320

// MARK: - 生成背景图
func generateDMGBackground() -> NSImage? {
    let size = NSSize(width: imageWidth, height: imageHeight)
    let image = NSImage(size: size)
    
    image.lockFocus()
    
    guard let context = NSGraphicsContext.current?.cgContext else {
        image.unlockFocus()
        return nil
    }
    
    let rect = CGRect(origin: .zero, size: CGSize(width: imageWidth, height: imageHeight))
    
    // ========================================
    // 1. 深色渐变背景
    // ========================================
    drawBackground(context: context, rect: rect)
    
    // ========================================
    // 2. 霓虹光晕效果
    // ========================================
    drawGlowEffects(context: context, rect: rect)
    
    // ========================================
    // 3. 网格装饰线（科技感）
    // ========================================
    drawGridLines(context: context, rect: rect)
    
    // ========================================
    // 4. 玻璃拟态拖拽区域面板
    // ========================================
    drawGlassPanel(context: context, rect: rect)
    
    // ========================================
    // 5. 拖拽箭头引导
    // ========================================
    drawArrow(context: context, rect: rect)
    
    // ========================================
    // 6. 品牌文字
    // ========================================
    drawText(rect: rect)
    
    // ========================================
    // 7. 底部装饰线
    // ========================================
    drawBottomAccent(context: context, rect: rect)
    
    image.unlockFocus()
    return image
}

// MARK: - 绘制深色渐变背景
func drawBackground(context: CGContext, rect: CGRect) {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    
    // 从深色到稍浅的渐变
    let colors = [
        CGColor(red: 0.02, green: 0.02, blue: 0.04, alpha: 1.0),
        CGColor(red: 0.05, green: 0.06, blue: 0.10, alpha: 1.0),
        CGColor(red: 0.03, green: 0.04, blue: 0.07, alpha: 1.0)
    ]
    let locations: [CGFloat] = [0.0, 0.5, 1.0]
    
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: locations) {
        // 径向渐变，中心稍亮
        context.drawRadialGradient(
            gradient,
            startCenter: CGPoint(x: rect.midX, y: rect.midY + 20),
            startRadius: 0,
            endCenter: CGPoint(x: rect.midX, y: rect.midY),
            endRadius: rect.width * 0.7,
            options: [.drawsAfterEndLocation]
        )
    }
}

// MARK: - 绘制霓虹光晕
func drawGlowEffects(context: CGContext, rect: CGRect) {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    
    // 左侧橙色光晕（App 图标位置 x=160, y=180 从顶部算，CG 中 y=320-180=140）
    let appIconCGY: CGFloat = rect.height - 180
    let orangeGlow = [
        CGColor(red: 0.99, green: 0.55, blue: 0.12, alpha: 0.15),
        CGColor(red: 0.99, green: 0.55, blue: 0.12, alpha: 0.0)
    ]
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: orangeGlow as CFArray, locations: [0.0, 1.0]) {
        context.drawRadialGradient(
            gradient,
            startCenter: CGPoint(x: 160, y: appIconCGY),
            startRadius: 0,
            endCenter: CGPoint(x: 160, y: appIconCGY),
            endRadius: 180,
            options: []
        )
    }
    
    // 右侧蓝色光晕（Applications 文件夹位置 x=440, y=180 从顶部算）
    let blueGlow = [
        CGColor(red: 0.2, green: 0.72, blue: 1.0, alpha: 0.12),
        CGColor(red: 0.2, green: 0.72, blue: 1.0, alpha: 0.0)
    ]
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: blueGlow as CFArray, locations: [0.0, 1.0]) {
        context.drawRadialGradient(
            gradient,
            startCenter: CGPoint(x: 440, y: appIconCGY),
            startRadius: 0,
            endCenter: CGPoint(x: 440, y: appIconCGY),
            endRadius: 180,
            options: []
        )
    }
    
    // 顶部紫色微光
    let purpleGlow = [
        CGColor(red: 0.62, green: 0.42, blue: 1.0, alpha: 0.08),
        CGColor(red: 0.62, green: 0.42, blue: 1.0, alpha: 0.0)
    ]
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: purpleGlow as CFArray, locations: [0.0, 1.0]) {
        context.drawRadialGradient(
            gradient,
            startCenter: CGPoint(x: rect.midX, y: rect.height - 30),
            startRadius: 0,
            endCenter: CGPoint(x: rect.midX, y: rect.height - 30),
            endRadius: 200,
            options: []
        )
    }
}

// MARK: - 绘制科技感网格线
func drawGridLines(context: CGContext, rect: CGRect) {
    context.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.03))
    context.setLineWidth(0.5)
    
    // 水平线
    let hSpacing: CGFloat = 40
    var y: CGFloat = 0
    while y < rect.height {
        context.move(to: CGPoint(x: 0, y: y))
        context.addLine(to: CGPoint(x: rect.width, y: y))
        y += hSpacing
    }
    
    // 垂直线
    let vSpacing: CGFloat = 40
    var x: CGFloat = 0
    while x < rect.width {
        context.move(to: CGPoint(x: x, y: 0))
        context.addLine(to: CGPoint(x: x, y: rect.height))
        x += vSpacing
    }
    
    context.strokePath()
}

// MARK: - 绘制玻璃拟态面板
func drawGlassPanel(context: CGContext, rect: CGRect) {
    // 中央拖拽区域的玻璃面板
    let panelRect = CGRect(
        x: 40,
        y: 20,
        width: rect.width - 80,
        height: rect.height - 90
    )
    let cornerRadius: CGFloat = 16
    let panelPath = CGPath(roundedRect: panelRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    
    // 半透明填充
    context.saveGState()
    context.addPath(panelPath)
    context.setFillColor(CGColor(red: 0.1, green: 0.11, blue: 0.15, alpha: 0.5))
    context.fillPath()
    
    // 玻璃边框 - 渐变描边效果
    context.addPath(panelPath)
    context.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.08))
    context.setLineWidth(1.0)
    context.strokePath()
    
    // 顶部高光线
    context.saveGState()
    context.addPath(panelPath)
    context.clip()
    
    let highlightRect = CGRect(x: panelRect.minX + 1, y: panelRect.maxY - 1, width: panelRect.width - 2, height: 1)
    context.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.1))
    context.fill(highlightRect)
    context.restoreGState()
    
    context.restoreGState()
}

// MARK: - 绘制拖拽箭头
func drawArrow(context: CGContext, rect: CGRect) {
    // 箭头位置：在两个图标之间（图标位置 x=160 和 x=440）
    // 注意：DMG 中图标位置是从左上角算的，但 Core Graphics 坐标系 y 轴翻转
    // DMG 图标 y=180（从顶部），背景高度320，所以 CG 中 y = 320 - 180 = 140
    let arrowY: CGFloat = 140
    let arrowStartX: CGFloat = 230
    let arrowEndX: CGFloat = 370
    let arrowMidY = arrowY
    
    // 箭头主线 - 使用品牌橙色渐变
    context.saveGState()
    
    // 虚线箭头体
    context.setStrokeColor(Colors.brandOrange.cgColor.copy(alpha: 0.6)!)
    context.setLineWidth(2.5)
    context.setLineDash(phase: 0, lengths: [8, 6])
    
    context.move(to: CGPoint(x: arrowStartX, y: arrowMidY))
    context.addLine(to: CGPoint(x: arrowEndX - 15, y: arrowMidY))
    context.strokePath()
    
    // 箭头头部（实心三角）
    context.setLineDash(phase: 0, lengths: [])
    context.setFillColor(Colors.brandOrange.cgColor.copy(alpha: 0.7)!)
    
    let arrowHeadSize: CGFloat = 12
    context.move(to: CGPoint(x: arrowEndX, y: arrowMidY))
    context.addLine(to: CGPoint(x: arrowEndX - arrowHeadSize, y: arrowMidY + arrowHeadSize * 0.6))
    context.addLine(to: CGPoint(x: arrowEndX - arrowHeadSize, y: arrowMidY - arrowHeadSize * 0.6))
    context.closePath()
    context.fillPath()
    
    context.restoreGState()
}

// MARK: - 绘制文字
func drawText(rect: CGRect) {
    // 应用标题 - 顶部居中
    let titleText = "HighlightMoment"
    let titleAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 22, weight: .bold),
        .foregroundColor: NSColor.white.withAlphaComponent(0.9),
        .kern: 1.5
    ]
    let titleSize = titleText.size(withAttributes: titleAttributes)
    let titlePoint = NSPoint(
        x: (rect.width - titleSize.width) / 2,
        y: rect.height - 55
    )
    titleText.draw(at: titlePoint, withAttributes: titleAttributes)
    
    // 副标题 - AI 标签
    let subtitleText = "AI Basketball Highlight Editor"
    let subtitleAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11, weight: .medium),
        .foregroundColor: Colors.brandOrange.withAlphaComponent(0.7),
        .kern: 0.8
    ]
    let subtitleSize = subtitleText.size(withAttributes: subtitleAttributes)
    let subtitlePoint = NSPoint(
        x: (rect.width - subtitleSize.width) / 2,
        y: rect.height - 75
    )
    subtitleText.draw(at: subtitlePoint, withAttributes: subtitleAttributes)
    
    // 拖拽提示文字 - 底部
    let hintText = "拖拽应用到 Applications 文件夹完成安装"
    let hintAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11, weight: .regular),
        .foregroundColor: NSColor.white.withAlphaComponent(0.4)
    ]
    let hintSize = hintText.size(withAttributes: hintAttributes)
    let hintPoint = NSPoint(
        x: (rect.width - hintSize.width) / 2,
        y: 30
    )
    hintText.draw(at: hintPoint, withAttributes: hintAttributes)

    // 首次打开提示 - 底部第二行
    let gatekeeperText = "首次打开若提示「无法验证开发者」：系统设置 → 隐私与安全性 → 仍要打开"
    let gatekeeperAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 10, weight: .regular),
        .foregroundColor: Colors.brandOrange.withAlphaComponent(0.55)
    ]
    let gatekeeperSize = gatekeeperText.size(withAttributes: gatekeeperAttributes)
    let gatekeeperPoint = NSPoint(
        x: (rect.width - gatekeeperSize.width) / 2,
        y: 50
    )
    gatekeeperText.draw(at: gatekeeperPoint, withAttributes: gatekeeperAttributes)
}

// MARK: - 绘制底部装饰线
func drawBottomAccent(context: CGContext, rect: CGRect) {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    
    // 底部渐变装饰线
    let lineY: CGFloat = 18
    let lineColors = [
        CGColor(red: 0.99, green: 0.55, blue: 0.12, alpha: 0.0),
        CGColor(red: 0.99, green: 0.55, blue: 0.12, alpha: 0.5),
        CGColor(red: 0.2, green: 0.72, blue: 1.0, alpha: 0.5),
        CGColor(red: 0.2, green: 0.72, blue: 1.0, alpha: 0.0)
    ]
    let lineLocations: [CGFloat] = [0.0, 0.35, 0.65, 1.0]
    
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: lineColors as CFArray, locations: lineLocations) {
        context.saveGState()
        context.clip(to: CGRect(x: 60, y: lineY, width: rect.width - 120, height: 1.5))
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: 60, y: lineY),
            end: CGPoint(x: rect.width - 60, y: lineY),
            options: []
        )
        context.restoreGState()
    }
}

// MARK: - 保存图片为 PNG
func saveImage(_ image: NSImage, to path: String) -> Bool {
    guard let tiffData = image.tiffRepresentation,
          let bitmapRep = NSBitmapImageRep(data: tiffData),
          let pngData = bitmapRep.representation(using: .png, properties: [:]) else {
        return false
    }
    
    do {
        try pngData.write(to: URL(fileURLWithPath: path))
        return true
    } catch {
        print("❌ 保存失败: \(error)")
        return false
    }
}

// MARK: - 主程序入口
print("🎨 开始生成 DMG 拖拽安装背景图...")
print("📐 尺寸: \(Int(imageWidth)) x \(Int(imageHeight))")

if let image = generateDMGBackground() {
    // 获取脚本所在目录
    let scriptPath = CommandLine.arguments[0]
    let scriptDir = (scriptPath as NSString).deletingLastPathComponent
    let outputPath = (scriptDir as NSString).appendingPathComponent("background.png")
    
    if saveImage(image, to: outputPath) {
        print("✅ 背景图生成成功!")
        print("📍 输出路径: \(outputPath)")
        print("")
        print("🎨 设计特点:")
        print("   • 深色渐变背景 (darkBg 色调)")
        print("   • 橙色/蓝色霓虹光晕")
        print("   • 科技感网格装饰")
        print("   • 玻璃拟态面板")
        print("   • 品牌橙色拖拽箭头引导")
        print("   • 品牌文字与安装提示")
    } else {
        print("❌ 背景图保存失败")
        exit(1)
    }
} else {
    print("❌ 背景图生成失败")
    exit(1)
}
