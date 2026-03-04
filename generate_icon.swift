#!/usr/bin/env swift

// ============================================================
// HighlightMoment App Icon Generator
// 使用 Core Graphics 绘制篮球高光主题图标
// 设计理念：深色背景 + 橙色篮球 + AI高光效果
// ============================================================

import Cocoa
import CoreGraphics

/// 图标尺寸配置
struct IconSize {
    let size: Int        // 逻辑尺寸
    let scale: Int       // 缩放倍率
    let filename: String // 输出文件名
    
    /// 实际像素尺寸
    var pixelSize: Int { size * scale }
}

/// 在指定尺寸的上下文中绘制图标
func drawIcon(in context: CGContext, size: CGFloat) {
    let rect = CGRect(x: 0, y: 0, width: size, height: size)
    let center = CGPoint(x: size / 2, y: size / 2)
    
    // ========== 1. 深色渐变背景 ==========
    let bgColors: [CGFloat] = [
        0.05, 0.06, 0.10, 1.0,  // 深蓝黑色（顶部）
        0.02, 0.02, 0.04, 1.0   // 近纯黑（底部）
    ]
    let bgColorSpace = CGColorSpaceCreateDeviceRGB()
    if let bgGradient = CGGradient(colorSpace: bgColorSpace, colorComponents: bgColors, locations: [0.0, 1.0], count: 2) {
        context.drawLinearGradient(bgGradient,
                                   start: CGPoint(x: 0, y: size),
                                   end: CGPoint(x: size, y: 0),
                                   options: [])
    }
    
    // ========== 2. 背景微光效果 ==========
    // 右上角橙色光晕
    let glowRadius = size * 0.6
    let glowCenter = CGPoint(x: size * 0.75, y: size * 0.75)
    let glowColors: [CGFloat] = [
        0.99, 0.55, 0.12, 0.15,  // brandOrange 半透明
        0.99, 0.55, 0.12, 0.0    // 完全透明
    ]
    if let glowGradient = CGGradient(colorSpace: bgColorSpace, colorComponents: glowColors, locations: [0.0, 1.0], count: 2) {
        context.drawRadialGradient(glowGradient,
                                    startCenter: glowCenter, startRadius: 0,
                                    endCenter: glowCenter, endRadius: glowRadius,
                                    options: [])
    }
    
    // 左下角蓝色光晕（neonBlue 呼应）
    let blueGlowCenter = CGPoint(x: size * 0.2, y: size * 0.2)
    let blueGlowColors: [CGFloat] = [
        0.2, 0.72, 1.0, 0.08,
        0.2, 0.72, 1.0, 0.0
    ]
    if let blueGlow = CGGradient(colorSpace: bgColorSpace, colorComponents: blueGlowColors, locations: [0.0, 1.0], count: 2) {
        context.drawRadialGradient(blueGlow,
                                    startCenter: blueGlowCenter, startRadius: 0,
                                    endCenter: blueGlowCenter, endRadius: size * 0.45,
                                    options: [])
    }
    
    // ========== 3. 篮球主体 ==========
    let ballRadius = size * 0.28
    let ballCenter = CGPoint(x: center.x, y: center.y + size * 0.02)
    
    // 篮球渐变填充
    context.saveGState()
    let ballPath = CGMutablePath()
    ballPath.addEllipse(in: CGRect(x: ballCenter.x - ballRadius,
                                    y: ballCenter.y - ballRadius,
                                    width: ballRadius * 2,
                                    height: ballRadius * 2))
    context.addPath(ballPath)
    context.clip()
    
    // 橙色渐变（从亮到暗，模拟3D球体）
    let ballColors: [CGFloat] = [
        1.0, 0.70, 0.25, 1.0,   // 亮橙色（高光区）
        0.99, 0.55, 0.12, 1.0,  // brandOrange
        0.75, 0.35, 0.05, 1.0   // 深橙色（阴影区）
    ]
    if let ballGradient = CGGradient(colorSpace: bgColorSpace, colorComponents: ballColors, locations: [0.0, 0.5, 1.0], count: 3) {
        context.drawRadialGradient(ballGradient,
                                    startCenter: CGPoint(x: ballCenter.x - ballRadius * 0.3,
                                                         y: ballCenter.y + ballRadius * 0.3),
                                    startRadius: 0,
                                    endCenter: ballCenter,
                                    endRadius: ballRadius * 1.1,
                                    options: [])
    }
    context.restoreGState()
    
    // ========== 4. 篮球纹线 ==========
    context.saveGState()
    context.addPath(ballPath)
    context.clip()
    
    let lineWidth = size * 0.012
    context.setStrokeColor(CGColor(red: 0.45, green: 0.22, blue: 0.05, alpha: 0.7))
    context.setLineWidth(lineWidth)
    context.setLineCap(.round)
    
    // 水平中线
    context.move(to: CGPoint(x: ballCenter.x - ballRadius, y: ballCenter.y))
    context.addLine(to: CGPoint(x: ballCenter.x + ballRadius, y: ballCenter.y))
    context.strokePath()
    
    // 垂直中线
    context.move(to: CGPoint(x: ballCenter.x, y: ballCenter.y - ballRadius))
    context.addLine(to: CGPoint(x: ballCenter.x, y: ballCenter.y + ballRadius))
    context.strokePath()
    
    // 左弧线
    let arcOffset = ballRadius * 0.45
    context.move(to: CGPoint(x: ballCenter.x - arcOffset, y: ballCenter.y - ballRadius))
    context.addQuadCurve(
        to: CGPoint(x: ballCenter.x - arcOffset - ballRadius * 0.15, y: ballCenter.y),
        control: CGPoint(x: ballCenter.x - arcOffset - ballRadius * 0.1, y: ballCenter.y - ballRadius * 0.5)
    )
    context.addQuadCurve(
        to: CGPoint(x: ballCenter.x - arcOffset, y: ballCenter.y + ballRadius),
        control: CGPoint(x: ballCenter.x - arcOffset - ballRadius * 0.1, y: ballCenter.y + ballRadius * 0.5)
    )
    context.strokePath()
    
    // 右弧线
    context.move(to: CGPoint(x: ballCenter.x + arcOffset, y: ballCenter.y - ballRadius))
    context.addQuadCurve(
        to: CGPoint(x: ballCenter.x + arcOffset + ballRadius * 0.15, y: ballCenter.y),
        control: CGPoint(x: ballCenter.x + arcOffset + ballRadius * 0.1, y: ballCenter.y - ballRadius * 0.5)
    )
    context.addQuadCurve(
        to: CGPoint(x: ballCenter.x + arcOffset, y: ballCenter.y + ballRadius),
        control: CGPoint(x: ballCenter.x + arcOffset + ballRadius * 0.1, y: ballCenter.y + ballRadius * 0.5)
    )
    context.strokePath()
    
    context.restoreGState()
    
    // ========== 5. 篮球高光（3D效果） ==========
    context.saveGState()
    context.addPath(ballPath)
    context.clip()
    
    let highlightCenter = CGPoint(x: ballCenter.x - ballRadius * 0.35,
                                   y: ballCenter.y + ballRadius * 0.35)
    let highlightColors: [CGFloat] = [
        1.0, 1.0, 1.0, 0.35,
        1.0, 1.0, 1.0, 0.0
    ]
    if let highlightGradient = CGGradient(colorSpace: bgColorSpace, colorComponents: highlightColors, locations: [0.0, 1.0], count: 2) {
        context.drawRadialGradient(highlightGradient,
                                    startCenter: highlightCenter, startRadius: 0,
                                    endCenter: highlightCenter, endRadius: ballRadius * 0.6,
                                    options: [])
    }
    context.restoreGState()
    
    // ========== 6. AI 高光闪烁效果（星芒） ==========
    let sparkCenter = CGPoint(x: ballCenter.x + ballRadius * 0.55,
                               y: ballCenter.y + ballRadius * 0.55)
    let sparkLength = size * 0.10
    let sparkWidth = size * 0.018
    
    // 星芒颜色：明亮的白色到橙色
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: 0), blur: size * 0.03,
                       color: CGColor(red: 0.99, green: 0.75, blue: 0.3, alpha: 0.9))
    
    // 绘制四角星芒
    for angle in stride(from: 0.0, to: Double.pi * 2, by: Double.pi / 2) {
        let cosA = CGFloat(cos(angle))
        let sinA = CGFloat(sin(angle))
        let cosP = CGFloat(cos(angle + .pi / 2))
        let sinP = CGFloat(sin(angle + .pi / 2))
        
        let sparkPath = CGMutablePath()
        sparkPath.move(to: CGPoint(x: sparkCenter.x + cosA * sparkLength,
                                    y: sparkCenter.y + sinA * sparkLength))
        sparkPath.addLine(to: CGPoint(x: sparkCenter.x + cosP * sparkWidth,
                                       y: sparkCenter.y + sinP * sparkWidth))
        sparkPath.addLine(to: CGPoint(x: sparkCenter.x - cosA * sparkLength,
                                       y: sparkCenter.y - sinA * sparkLength))
        sparkPath.addLine(to: CGPoint(x: sparkCenter.x - cosP * sparkWidth,
                                       y: sparkCenter.y - sinP * sparkWidth))
        sparkPath.closeSubpath()
        
        context.addPath(sparkPath)
    }
    context.setFillColor(CGColor(red: 1.0, green: 0.95, blue: 0.85, alpha: 0.95))
    context.fillPath()
    
    // 旋转45度的小星芒
    for angle in stride(from: Double.pi / 4, to: Double.pi * 2, by: Double.pi / 2) {
        let cosA = CGFloat(cos(angle))
        let sinA = CGFloat(sin(angle))
        let cosP = CGFloat(cos(angle + .pi / 2))
        let sinP = CGFloat(sin(angle + .pi / 2))
        
        let smallLength = sparkLength * 0.55
        let smallWidth = sparkWidth * 0.6
        
        let sparkPath = CGMutablePath()
        sparkPath.move(to: CGPoint(x: sparkCenter.x + cosA * smallLength,
                                    y: sparkCenter.y + sinA * smallLength))
        sparkPath.addLine(to: CGPoint(x: sparkCenter.x + cosP * smallWidth,
                                       y: sparkCenter.y + sinP * smallWidth))
        sparkPath.addLine(to: CGPoint(x: sparkCenter.x - cosA * smallLength,
                                       y: sparkCenter.y - sinA * smallLength))
        sparkPath.addLine(to: CGPoint(x: sparkCenter.x - cosP * smallWidth,
                                       y: sparkCenter.y - sinP * smallWidth))
        sparkPath.closeSubpath()
        
        context.addPath(sparkPath)
    }
    context.setFillColor(CGColor(red: 1.0, green: 0.95, blue: 0.85, alpha: 0.7))
    context.fillPath()
    
    // 星芒中心亮点
    let dotRadius = size * 0.012
    context.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0))
    context.fillEllipse(in: CGRect(x: sparkCenter.x - dotRadius,
                                    y: sparkCenter.y - dotRadius,
                                    width: dotRadius * 2,
                                    height: dotRadius * 2))
    context.restoreGState()
    
    // ========== 7. 篮球外圈光晕 ==========
    context.saveGState()
    let outerGlowColors: [CGFloat] = [
        0.99, 0.55, 0.12, 0.0,
        0.99, 0.55, 0.12, 0.12,
        0.99, 0.55, 0.12, 0.0
    ]
    if let outerGlow = CGGradient(colorSpace: bgColorSpace, colorComponents: outerGlowColors, locations: [0.7, 0.85, 1.0], count: 3) {
        context.drawRadialGradient(outerGlow,
                                    startCenter: ballCenter, startRadius: ballRadius * 0.9,
                                    endCenter: ballCenter, endRadius: ballRadius * 1.4,
                                    options: [])
    }
    context.restoreGState()
    
    // ========== 8. 底部文字区域的微妙装饰线 ==========
    let lineY = size * 0.22
    let lineStartX = size * 0.25
    let lineEndX = size * 0.75
    
    // 左侧渐变线
    context.saveGState()
    let decoLineColors: [CGFloat] = [
        0.99, 0.55, 0.12, 0.0,
        0.99, 0.55, 0.12, 0.4,
        0.99, 0.55, 0.12, 0.0
    ]
    if let decoGradient = CGGradient(colorSpace: bgColorSpace, colorComponents: decoLineColors, locations: [0.0, 0.5, 1.0], count: 3) {
        context.setLineWidth(size * 0.004)
        let decoPath = CGMutablePath()
        decoPath.move(to: CGPoint(x: lineStartX, y: lineY))
        decoPath.addLine(to: CGPoint(x: lineEndX, y: lineY))
        context.addPath(decoPath)
        context.replacePathWithStrokedPath()
        context.clip()
        context.drawLinearGradient(decoGradient,
                                   start: CGPoint(x: lineStartX, y: lineY),
                                   end: CGPoint(x: lineEndX, y: lineY),
                                   options: [])
    }
    context.restoreGState()
}

/// 生成指定尺寸的 PNG 图标
func generateIcon(pixelSize: Int, outputPath: String) -> Bool {
    let size = CGFloat(pixelSize)
    
    // 创建位图上下文
    guard let context = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        print("❌ 无法创建图形上下文: \(pixelSize)x\(pixelSize)")
        return false
    }
    
    // 绘制图标
    drawIcon(in: context, size: size)
    
    // 导出为 PNG
    guard let image = context.makeImage() else {
        print("❌ 无法生成图像")
        return false
    }
    
    let url = URL(fileURLWithPath: outputPath)
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        print("❌ 无法创建图像目标: \(outputPath)")
        return false
    }
    
    CGImageDestinationAddImage(destination, image, nil)
    
    if CGImageDestinationFinalize(destination) {
        print("✅ 已生成: \(outputPath) (\(pixelSize)x\(pixelSize))")
        return true
    } else {
        print("❌ 保存失败: \(outputPath)")
        return false
    }
}

// ============================================================
// 主程序入口
// ============================================================

let outputDir = "/Users/grifftwu/IdeaProjects/HighlightMoment/HighlightMoment/Assets.xcassets/AppIcon.appiconset"

// 定义需要生成的图标尺寸
let icons: [IconSize] = [
    IconSize(size: 1024, scale: 1, filename: "app_icon_1024.png"),    // iOS universal
    IconSize(size: 512, scale: 1, filename: "app_icon_512.png"),      // macOS 1x
    IconSize(size: 512, scale: 2, filename: "app_icon_512@2x.png"),   // macOS 2x
]

print("🎨 开始生成 HighlightMoment 应用图标...")
print("📁 输出目录: \(outputDir)")
print("")

var allSuccess = true
for icon in icons {
    let outputPath = "\(outputDir)/\(icon.filename)"
    if !generateIcon(pixelSize: icon.pixelSize, outputPath: outputPath) {
        allSuccess = false
    }
}

print("")
if allSuccess {
    print("🎉 所有图标生成完成！")
} else {
    print("⚠️ 部分图标生成失败，请检查错误信息")
}
