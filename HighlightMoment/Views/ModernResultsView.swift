//
//  ModernResultsView.swift
//  HighlightMoment
//
//  Created by grifft wu on 2026/1/19.
//
import SwiftUI
#if os(macOS)
import AppKit
import AVFoundation
#endif

struct ModernResultsView: View {
    @StateObject private var viewModel = ResultsViewModel()
    
    var body: some View {
        ScrollView {
            if viewModel.clips.isEmpty {
                // 空状态视图
                VStack(spacing: 16) {
                    Image(systemName: "film.fill")
                        .font(.system(size: 64))
                        .foregroundColor(.secondary.opacity(0.3))
                    
                    Text("No Highlights Yet")
                        .font(.title2)
                        .foregroundColor(.secondary)
                    
                    Text("Process a video to generate basketball highlights")
                        .font(.subheadline)
                        .foregroundColor(.secondary.opacity(0.7))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(40)
            } else {
                HStack {
                    Text("Latest Highlights")
                        .font(.headline)
                        .foregroundColor(.secondary)
                    
                    Spacer()
                    
                    Button(action: {
                        ClipManager.shared.openClipsDirectory()
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "folder.fill")
                            Text("Open Folder")
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.8))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        if hovering {
                            NSCursor.pointingHand.push()
                        } else {
                            NSCursor.pop()
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 8)
                
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 20)], spacing: 20) {
                    ForEach(viewModel.clips) { clip in
                        HighlightClipCard(clip: clip)
                    }
                }
                .padding(24)
            }
        }
        .onAppear {
            viewModel.loadClips()
        }
    }
}

struct HighlightClipCard: View {
    let clip: HighlightClip
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 封面
            ZStack {
                Rectangle()
                    .fill(LinearGradient(colors: [.gray.opacity(0.2), .gray.opacity(0.1)], startPoint: .top, endPoint: .bottom))
                    .aspectRatio(16/9, contentMode: .fit)
                
                // 使用缓存的缩略图，避免重复生成
                Group {
                    if let thumbnail = clip.thumbnail {
                        #if os(macOS)
                        Image(nsImage: thumbnail)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                        #else
                        Image(uiImage: thumbnail)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                        #endif
                    } else {
                        // 默认封面
                        Image(systemName: "play.circle.fill")
                            .font(.title)
                            .foregroundColor(.white.opacity(0.8))
                    }
                }
            }
            
            // 信息
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(clip.title)
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(1)  // 限制标题行数
                    Spacer()
                    Text(String(format: "%.1fs", clip.duration))
                        .font(.caption)
                        .padding(4)
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(4)
                }
                
                HStack {
                    Text("Goals: \(clip.goalsCount)")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(formatDate(clip.timestamp))")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)  // 限制日期显示行数
                }
            }
            .padding(12)
        }
        .background(Color.white.opacity(0.03))
        .cornerRadius(12)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.05), lineWidth: 1))
        .onTapGesture {
            playClip()
        }
        .id(clip.id)  // 为每个卡片添加唯一ID，有助于列表更新性能
    }
    
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
    
    private func playClip() {
        #if os(macOS)
        NSWorkspace.shared.open(clip.videoURL)
        #endif
    }
}
