import SwiftUI
import UIKit

struct TakesLibraryView: View {
    @EnvironmentObject private var library: TakeLibrary
    @EnvironmentObject private var store: SettingsStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if library.takes.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "film.stack")
                            .font(.system(size: 44))
                            .foregroundColor(.secondary)
                        Text("还没有拍摄素材")
                            .font(.headline)
                        Text("在拍摄页按红色按钮开始录制。素材也会出现在“文件”App →“我的 iPhone”→ CamTrack 里。")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(32)
                    .accessibilityIdentifier("emptyLibrary")
                } else {
                    List {
                        ForEach(library.takes) { take in
                            NavigationLink(value: take) {
                                TakeRow(take: take)
                            }
                            .accessibilityIdentifier("takeRow-\(take.name)")
                        }
                        .onDelete { offsets in
                            let doomed = offsets.map { library.takes[$0] }
                            doomed.forEach { library.delete($0) }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("素材库")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: TakeSummary.self) { take in
                TakeDetailView(take: take)
                    .environmentObject(store)
                    .environmentObject(library)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear { library.reload() }
        }
    }
}

struct TakeRow: View {
    let take: TakeSummary

    var body: some View {
        HStack(spacing: 12) {
            ThumbnailView(url: TakeStorage.directory(for: take.name).appendingPathComponent(TakeStorage.thumbFileName))
            VStack(alignment: .leading, spacing: 4) {
                Text(take.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("\(take.videoWidth)×\(take.videoHeight) · \(take.fps) fps · \(take.codec.uppercased())\(take.hdr ? " · HDR" : "")")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text(String(format: "%.1f 秒 · %d 帧 · 跟踪 %.0f%% · 标记 %d", take.duration, take.frameCount, take.trackingNormalRatio * 100, take.nullCount))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct ThumbnailView: View {
    let url: URL

    var body: some View {
        Group {
            if let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Color.gray.opacity(0.3)
                    Image(systemName: "video").foregroundColor(.secondary)
                }
            }
        }
        .frame(width: 88, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
