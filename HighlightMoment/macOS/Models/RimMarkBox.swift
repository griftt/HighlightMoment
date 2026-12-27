//
//  RimMarkBox.swift
//  HighlightMoment
//
//  用户在预览帧上手动圈出的篮筐区域。
//  坐标与 SDK 一致：归一化 0-1、左上角原点、y 向下。
//

import CoreGraphics

struct RimMarkBox: Equatable {
    /// 归一化矩形（x/y/width/height 均在 0-1）
    var rect: CGRect

    /// 小于这个边长视为误触，不采用（兼容远景/竖屏画面里的细扁铁圈）
    static let minimumSide: CGFloat = 0.003

    var isUsable: Bool {
        rect.width >= Self.minimumSide && rect.height >= Self.minimumSide
    }

    /// 由拖拽的起点、终点构造：自动排序，并裁剪到画面内
    static func fromDrag(_ a: CGPoint, _ b: CGPoint) -> RimMarkBox {
        let x = min(a.x, b.x)
        let y = min(a.y, b.y)
        let w = abs(a.x - b.x)
        let h = abs(a.y - b.y)
        let bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
        let clamped = CGRect(x: x, y: y, width: w, height: h).intersection(bounds)
        return RimMarkBox(rect: clamped.isNull ? .zero : clamped)
    }

    /// 画面旋转 180° 后，同一块区域对应的框
    func rotated180() -> RimMarkBox {
        RimMarkBox(
            rect: CGRect(
                x: 1 - rect.maxX,
                y: 1 - rect.maxY,
                width: rect.width,
                height: rect.height
            )
        )
    }

    /// 把视图坐标系里的拖拽矩形映射成归一化框；太小则返回 nil
    static func fromViewRect(_ viewRect: CGRect, imageFrame: CGRect) -> RimMarkBox? {
        guard imageFrame.width > 0, imageFrame.height > 0 else { return nil }
        let normalized = CGRect(
            x: (viewRect.minX - imageFrame.minX) / imageFrame.width,
            y: (viewRect.minY - imageFrame.minY) / imageFrame.height,
            width: viewRect.width / imageFrame.width,
            height: viewRect.height / imageFrame.height
        )
        let box = RimMarkBox.fromDrag(
            CGPoint(x: normalized.minX, y: normalized.minY),
            CGPoint(x: normalized.maxX, y: normalized.maxY)
        )
        return box.isUsable ? box : nil
    }

    /// 归一化框 → 视图坐标系里的矩形
    func viewRect(in imageFrame: CGRect) -> CGRect {
        CGRect(
            x: imageFrame.minX + rect.minX * imageFrame.width,
            y: imageFrame.minY + rect.minY * imageFrame.height,
            width: rect.width * imageFrame.width,
            height: rect.height * imageFrame.height
        )
    }
}
