//
//  CourtBlueprintWatermark.swift
//  HighlightMoment
//
//  极细腻的篮球半场几何线框暗纹（三分弧 + 禁区 + 罚球弧 + 中圈）
//

import SwiftUI

struct CourtBlueprintWatermark: View {
    let tint: Color
    let opacity: Double

    var body: some View {
        Canvas { context, size in
            let stroke = StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round)
            let color = tint.opacity(opacity)
            let cx = size.width * 0.5

            // 顶部禁区
            let keyW = min(size.width * 0.28, 176)
            let keyH = size.height * 0.44
            let keyRect = CGRect(x: cx - keyW / 2, y: -1, width: keyW, height: keyH)
            context.stroke(Path(keyRect), with: .color(color), style: stroke)

            // 罚球弧
            var ftArc = Path()
            ftArc.addArc(
                center: CGPoint(x: cx, y: keyH),
                radius: keyW * 0.34,
                startAngle: .degrees(0),
                endAngle: .degrees(180),
                clockwise: false
            )
            context.stroke(ftArc, with: .color(color), style: stroke)

            // 三分大弧线
            var threeArc = Path()
            threeArc.addArc(
                center: CGPoint(x: cx, y: 18),
                radius: min(size.width * 0.36, size.height * 0.78),
                startAngle: .degrees(14),
                endAngle: .degrees(166),
                clockwise: false
            )
            context.stroke(threeArc, with: .color(color), style: stroke)

            // 底部中圈弧
            var centerArc = Path()
            centerArc.addArc(
                center: CGPoint(x: cx, y: size.height + 10),
                radius: 44,
                startAngle: .degrees(180),
                endAngle: .degrees(360),
                clockwise: false
            )
            context.stroke(centerArc, with: .color(color), style: stroke)
        }
    }
}
