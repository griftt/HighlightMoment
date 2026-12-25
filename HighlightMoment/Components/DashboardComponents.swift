//
//  DashboardComponents.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/1/19.
//

import SwiftUI
#if os(macOS)
import AppKit
#endif
// 1. 顶部图标按钮
struct HeaderIconBtn: View {
    let icon: String
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 16))
            .foregroundColor(.secondary)
            .frame(width: 32, height: 32)
            .background(Color.white.opacity(0.05))
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.1), lineWidth: 0.5))
    }
}


// 2. 侧边栏按钮（与全局品牌橙选中态统一，滑块过渡 + 零分支切换开销）
struct SidebarBtn: View {
    let title: String
    let icon: String
    let tag: String
    @Binding var selection: String
    let namespace: Namespace.ID
    @ObservedObject private var theme = ThemeManager.shared
    @State private var isHovering = false
    
    private var isSelected: Bool { selection == tag }
    
    var body: some View {
        Button(action: {
            guard selection != tag else { return }
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                selection = tag
            }
        }) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: isSelected ? .bold : .medium))
                    .foregroundColor(isSelected ? .brandOrange : (isHovering ? .white.opacity(0.88) : .secondary))
                    .frame(width: 22)
                
                Text(title)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .medium, design: .rounded))
                    .foregroundColor(isSelected ? .white : (isHovering ? .white.opacity(0.92) : .secondary))
                
                Spacer()
                
                Circle()
                    .fill(Color.brandOrange)
                    .frame(width: 6, height: 6)
                    .opacity(isSelected ? 1 : 0)
                    .scaleEffect(isSelected ? 1 : 0.5)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(isHovering && !isSelected ? 0.055 : 0))
                    if isSelected {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.09))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                            )
                            .matchedGeometryEffect(id: "sidebarActiveTab", in: namespace)
                    }
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering in
            guard hovering != isHovering else { return }
            withAnimation(.easeOut(duration: 0.12)) {
                isHovering = hovering
            }
        }
    }
}

// 3. HUD 统计小方块
struct HudStatBox: View {
    let label: String
    let value: String
    let icon: String
    let color: Color
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon)
                    .foregroundColor(color)
                Spacer()
                Text(value)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
            }
            Text(label)
                .font(.caption2)
                .fontWeight(.bold)
                .foregroundColor(.secondary)
        }
        .padding(16)
        .frame(minWidth: 110, maxWidth: .infinity, minHeight: 80)
        .glassCard()
    }
}

// 4. 通用占位视图
struct PlaceholderView: View {
    let title: String
    let icon: String
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 48))
                .foregroundColor(.secondary.opacity(0.3))
            Text(title)
                .font(.title3)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
