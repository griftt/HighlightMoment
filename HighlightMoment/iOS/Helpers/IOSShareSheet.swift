#if os(iOS)
//
//  IOSShareSheet.swift
//  HighlightMoment
//
//  原生系统分享面板封装（单条极速转发与集锦一键分享）
//

import SwiftUI
import UIKit

struct IOSSharePayload: Identifiable, Equatable {
    let id = UUID()
    let items: [URL]
}

struct IOSShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
#endif
