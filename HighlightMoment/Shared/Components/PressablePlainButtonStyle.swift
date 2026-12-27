//
//  PressablePlainButtonStyle.swift
//  HighlightMoment
//
//  无边框按钮的通用按压反馈：按下去轻微缩小 + 变暗，松手回弹。
//

import SwiftUI

struct PressablePlainButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.96
    var pressedOpacity: Double = 0.9

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1)
            .opacity(configuration.isPressed ? pressedOpacity : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension AnyTransition {
    /// 步骤页左右滑动切换：direction 为 1 表示前进
    static func stepSlide(_ direction: Int) -> AnyTransition {
        let dx = CGFloat(direction) * 26
        return .asymmetric(
            insertion: .offset(x: dx).combined(with: .opacity),
            removal: .offset(x: -dx).combined(with: .opacity)
        )
    }
}
