//
//  ClipContextMenuHost.swift
//  HighlightMoment
//
//  高颜值原生 AppKit NSMenu 右键宿主：
//  - 左键点击/悬停完全穿透给 SwiftUI，右键按下时静态构建原生 NSMenu（100% 零闪烁）
//  - 强制深色外观、统一 SF Symbol 尺寸与语义配色
//  - 支持真实美式桌球图标、彩色标签圆点与 macOS 原生 sectionHeader
//

#if os(macOS)
import SwiftUI
import AppKit

enum ClipContextMenuIcon {
    case symbol(String, color: NSColor? = nil)
    case billiardBall(Int)
    case colorDot(NSColor)
}

struct ClipContextMenuEntry {
    let title: String
    let subtitle: String?
    let isChecked: Bool
    let isEnabled: Bool
    let isDestructive: Bool
    let isSectionHeader: Bool
    let icon: ClipContextMenuIcon?
    let action: (() -> Void)?
    let children: [ClipContextMenuEntry]?
    let isSeparator: Bool

    static var separator: ClipContextMenuEntry {
        ClipContextMenuEntry(
            title: "",
            subtitle: nil,
            isChecked: false,
            isEnabled: true,
            isDestructive: false,
            isSectionHeader: false,
            icon: nil,
            action: nil,
            children: nil,
            isSeparator: true
        )
    }

    static func header(_ title: String) -> ClipContextMenuEntry {
        ClipContextMenuEntry(
            title: title,
            subtitle: nil,
            isChecked: false,
            isEnabled: false,
            isDestructive: false,
            isSectionHeader: true,
            icon: nil,
            action: nil,
            children: nil,
            isSeparator: false
        )
    }

    static func item(
        _ title: String,
        subtitle: String? = nil,
        icon: ClipContextMenuIcon? = nil,
        checked: Bool = false,
        enabled: Bool = true,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> ClipContextMenuEntry {
        ClipContextMenuEntry(
            title: title,
            subtitle: subtitle,
            isChecked: checked,
            isEnabled: enabled,
            isDestructive: destructive,
            isSectionHeader: false,
            icon: icon,
            action: action,
            children: nil,
            isSeparator: false
        )
    }

    static func submenu(
        _ title: String,
        icon: ClipContextMenuIcon? = nil,
        enabled: Bool = true,
        children: [ClipContextMenuEntry]
    ) -> ClipContextMenuEntry {
        ClipContextMenuEntry(
            title: title,
            subtitle: nil,
            isChecked: false,
            isEnabled: enabled,
            isDestructive: false,
            isSectionHeader: false,
            icon: icon,
            action: nil,
            children: children,
            isSeparator: false
        )
    }
}

struct NativeContextMenuOverlay: NSViewRepresentable {
    let buildEntries: () -> [ClipContextMenuEntry]

    func makeNSView(context: Context) -> RightClickMenuNSView {
        let view = RightClickMenuNSView()
        view.buildEntries = buildEntries
        return view
    }

    func updateNSView(_ nsView: RightClickMenuNSView, context: Context) {
        nsView.buildEntries = buildEntries
    }
}

final class RightClickMenuNSView: NSView {
    var buildEntries: (() -> [ClipContextMenuEntry])?
    private var retainedHandlers: [MenuActionTrampoline] = []

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent else { return nil }
        let isRightClick = event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        guard isRightClick else { return nil }
        return bounds.contains(point) ? self : nil
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let entries = buildEntries?(), !entries.isEmpty else { return nil }
        retainedHandlers.removeAll()
        return makeMenu(from: entries)
    }

    private func makeMenu(from entries: [ClipContextMenuEntry]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.appearance = NSAppearance(named: .darkAqua)
        menu.minimumWidth = 196

        for entry in entries {
            if entry.isSeparator {
                menu.addItem(.separator())
                continue
            }
            if entry.isSectionHeader {
                let headerItem = NSMenuItem.sectionHeader(title: entry.title)
                menu.addItem(headerItem)
                continue
            }

            let item = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
            item.isEnabled = entry.isEnabled
            item.state = entry.isChecked ? .on : .off
            if let attr = makeAttributedTitleIfNeeded(for: entry) {
                item.attributedTitle = attr
            }
            item.image = makeIconImage(for: entry)

            if let children = entry.children {
                item.submenu = makeMenu(from: children)
            } else if let action = entry.action {
                let trampoline = MenuActionTrampoline(action: action)
                retainedHandlers.append(trampoline)
                item.target = trampoline
                item.action = #selector(MenuActionTrampoline.invoke)
            }
            menu.addItem(item)
        }
        return menu
    }

    /// 常规项不覆盖 attributedTitle，保留 macOS 原生高亮纯白清晰度；
    /// 仅在需要副标题或红色危险态时使用系统语义色构造富文本。
    private func makeAttributedTitleIfNeeded(for entry: ClipContextMenuEntry) -> NSAttributedString? {
        let hasSubtitle = (entry.subtitle?.isEmpty == false)
        guard entry.isDestructive || hasSubtitle else { return nil }

        let mainColor: NSColor
        if !entry.isEnabled {
            mainColor = .tertiaryLabelColor
        } else if entry.isDestructive {
            mainColor = NSColor(srgbRed: 1.0, green: 0.36, blue: 0.32, alpha: 1.0)
        } else {
            mainColor = .labelColor
        }

        let attr = NSMutableAttributedString(
            string: entry.title,
            attributes: [
                .font: NSFont.menuFont(ofSize: 13),
                .foregroundColor: mainColor
            ]
        )

        if let subtitle = entry.subtitle, !subtitle.isEmpty {
            attr.append(NSAttributedString(
                string: "  \(subtitle)",
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular),
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
            ))
        }
        return attr
    }

    private func makeIconImage(for entry: ClipContextMenuEntry) -> NSImage? {
        guard let icon = entry.icon else { return nil }
        switch icon {
        case .symbol(let name, let color):
            let tint: NSColor
            if !entry.isEnabled {
                tint = NSColor.white.withAlphaComponent(0.32)
            } else if entry.isDestructive {
                tint = NSColor(srgbRed: 1.0, green: 0.34, blue: 0.30, alpha: 1.0)
            } else if let color {
                tint = color
            } else {
                tint = NSColor.white.withAlphaComponent(0.80)
            }
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
                .applying(.init(paletteColors: [tint]))
            return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(config)

        case .billiardBall(let number):
            return Self.drawBilliardBallImage(number: number, diameter: 16)

        case .colorDot(let color):
            return Self.drawColorDotImage(color: color, canvasSize: 14, dotDiameter: 8.5)
        }
    }

    /// 绘制 16×16 精致美式桌球图标（1–8 实色球，9–15+ 彩条花球）
    private static func drawBilliardBallImage(number: Int, diameter: CGFloat) -> NSImage {
        let size = NSSize(width: diameter, height: diameter)
        let image = NSImage(size: size, flipped: false) { rect in
            let bounds = rect.insetBy(dx: 0.5, dy: 0.5)
            let circlePath = NSBezierPath(ovalIn: bounds)
            let baseColor = NSColor(BilliardBallBadge.ballColor(for: number))

            NSGraphicsContext.saveGraphicsState()
            circlePath.addClip()

            if number >= 9 {
                NSColor(srgbRed: 0.94, green: 0.94, blue: 0.96, alpha: 1.0).setFill()
                bounds.fill()
                let bandH = bounds.height * 0.58
                let bandRect = NSRect(
                    x: bounds.minX,
                    y: bounds.midY - bandH / 2,
                    width: bounds.width,
                    height: bandH
                )
                baseColor.setFill()
                bandRect.fill()
            } else {
                baseColor.setFill()
                bounds.fill()
            }

            // 左上高光 + 右下立体暗部
            if let grad = NSGradient(colorsAndLocations:
                (NSColor.white.withAlphaComponent(number == 8 ? 0.28 : 0.38), 0.0),
                (NSColor.clear, 0.55),
                (NSColor.black.withAlphaComponent(0.32), 1.0)
            ) {
                grad.draw(
                    fromCenter: NSPoint(x: bounds.minX + bounds.width * 0.32, y: bounds.maxY - bounds.height * 0.28),
                    radius: 0.5,
                    toCenter: NSPoint(x: bounds.midX, y: bounds.midY),
                    radius: bounds.width * 0.72,
                    options: []
                )
            }

            // 中央白圆心
            let isTwoDigits = number >= 10
            let coreDiameter = bounds.width * (isTwoDigits ? 0.62 : 0.54)
            let coreRect = NSRect(
                x: bounds.midX - coreDiameter / 2,
                y: bounds.midY - coreDiameter / 2,
                width: coreDiameter,
                height: coreDiameter
            )
            NSColor.white.withAlphaComponent(0.96).setFill()
            NSBezierPath(ovalIn: coreRect).fill()

            // 数字
            let text = "\(number)" as NSString
            let fontSize = bounds.width * (isTwoDigits ? 0.37 : 0.45)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .heavy),
                .foregroundColor: NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1.0)
            ]
            let textSize = text.size(withAttributes: attrs)
            let textOrigin = NSPoint(
                x: bounds.midX - textSize.width / 2,
                y: bounds.midY - textSize.height / 2 - 0.2
            )
            text.draw(at: textOrigin, withAttributes: attrs)

            NSGraphicsContext.restoreGraphicsState()

            // 外描边（黑八配微亮边）
            let strokeColor = number == 8
                ? NSColor.white.withAlphaComponent(0.34)
                : NSColor.black.withAlphaComponent(0.30)
            strokeColor.setStroke()
            circlePath.lineWidth = 0.75
            circlePath.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func drawColorDotImage(color: NSColor, canvasSize: CGFloat, dotDiameter: CGFloat) -> NSImage {
        let size = NSSize(width: canvasSize, height: canvasSize)
        let image = NSImage(size: size, flipped: false) { rect in
            let dotRect = NSRect(
                x: rect.midX - dotDiameter / 2,
                y: rect.midY - dotDiameter / 2,
                width: dotDiameter,
                height: dotDiameter
            )
            color.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            NSColor.white.withAlphaComponent(0.28).setStroke()
            let ring = NSBezierPath(ovalIn: dotRect.insetBy(dx: 0.3, dy: 0.3))
            ring.lineWidth = 0.6
            ring.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }
}

private final class MenuActionTrampoline: NSObject {
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
    }

    @objc func invoke() {
        action()
    }
}

extension View {
    func nativeContextMenu(_ buildEntries: @escaping () -> [ClipContextMenuEntry]) -> some View {
        overlay(NativeContextMenuOverlay(buildEntries: buildEntries))
    }
}
#endif
