import SwiftUI
import UIKit

struct HistoryView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var downloads: DownloadManager

    @State private var segment: Segment = .parsed
    @State private var pendingDelete: CompletedRecord?

    enum Segment: String, CaseIterable, Identifiable {
        case parsed = "解析历史"
        case downloaded = "已下载"
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $segment) {
                    ForEach(Segment.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 8)

                if segment == .parsed {
                    parsedList
                } else {
                    downloadedList
                }
            }
            .background(Color.groupedBackground.ignoresSafeArea())
            .navigationTitle("历史")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if segment == .parsed && !store.history.isEmpty {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("清空") {
                            store.clearHistory()
                        }
                        .font(.footnote.weight(.medium))
                        .tint(Theme.indigo)
                    }
                }
            }
            .alert("提示", isPresented: Binding(
                get: { downloads.notice != nil },
                set: { if !$0 { downloads.clearNotice() } }
            )) {
                Button("好", role: .cancel) { downloads.clearNotice() }
            } message: {
                Text(downloads.notice ?? "")
            }
            .alert("删除下载记录？", isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ), presenting: pendingDelete) { record in
                Button("删除记录和本地文件", role: .destructive) {
                    downloads.deleteRecord(id: record.id)
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) {
                    pendingDelete = nil
                }
            } message: { record in
                Text("将同时删除本地文件「\(record.filename)」，此操作不可恢复。")
            }
        }
    }

    // MARK: 解析历史

    private var parsedList: some View {
        ScrollView {
            if store.history.isEmpty {
                EmptyStateView(
                    icon: "clock.arrow.circlepath",
                    title: "还没有解析记录",
                    message: "成功解析过的链接会保存在这里，点一下就能重新解析。"
                )
                .padding(.top, 80)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(store.history) { item in
                        parsedCard(item)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
        }
    }

    private func parsedCard(_ item: HistoryItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                store.selectedTab = .home
                store.parse(url: item.url)
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        if !item.platform.isEmpty {
                            PlatformBadge(text: item.platform)
                        }
                        if !item.uploader.isEmpty {
                            Text(item.uploader).lineLimit(1)
                        }
                        if item.duration > 0 {
                            Text(formatDuration(item.duration))
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Text(formatHistoryDate(item.date))
                            .font(.caption2)
                            .foregroundStyle(Color.tertiaryLabel)
                        if !item.note.isEmpty {
                            Text("· \(item.note)")
                                .font(.caption2)
                                .foregroundStyle(Color.tertiaryLabel)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right.circle.fill")
                            .foregroundStyle(Theme.indigo.opacity(0.75))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    store.selectedTab = .home
                    store.parse(url: item.url)
                } label: {
                    Label("重新解析", systemImage: "arrow.clockwise")
                }
                Button {
                    UIPasteboard.general.string = item.url
                } label: {
                    Label("复制链接", systemImage: "doc.on.doc")
                }
                Button(role: .destructive) {
                    store.removeHistory(id: item.id)
                } label: {
                    Label("删除记录", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.fieldBackground)
                    .clipShape(Circle())
            }
        }
        .card(padding: 14)
    }

    // MARK: 已下载

    private var downloadedList: some View {
        ScrollView {
            if downloads.records.isEmpty {
                EmptyStateView(
                    icon: "tray.and.arrow.down",
                    title: "还没有下载记录",
                    message: "下载完成的视频会记录在这里，重新打开 App 也能找到。"
                )
                .padding(.top, 80)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(downloads.records, id: \.id) { record in
                        recordCard(record)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
        }
    }

    private func recordCard(_ record: CompletedRecord) -> some View {
        let exists = !record.localPath.isEmpty && FileManager.default.fileExists(atPath: record.localPath)
        let url = URL(fileURLWithPath: record.localPath)
        return VStack(alignment: .leading, spacing: 8) {
            Text(record.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                TagView(text: record.quality, color: Theme.indigo)
                if record.format.isAudio {
                    TagView(text: "仅音频", color: Theme.green)
                }
                if record.savedToPhotos {
                    TagView(text: "已存相册", color: Theme.green)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Text(formatHistoryDate(record.createdAt))
                if exists {
                    Text("· \(formatBytes(DownloadManager.fileSize(url)))")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            if !exists {
                Label("本地文件已被删除，无法再次保存或分享", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(Theme.amber)
            }

            HStack(spacing: 8) {
                if exists && record.format.photosOk && !record.format.isAudio && !record.savedToPhotos {
                    if downloads.savingRecordIDs.contains(record.id) {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("保存中…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Button {
                            downloads.saveRecordToPhotos(id: record.id)
                        } label: {
                            Label("存相册", systemImage: "photo")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(Theme.indigo)
                    }
                }
                if exists {
                    ShareLink(item: url) {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(Theme.indigo)
                }
                Button(role: .destructive) {
                    pendingDelete = record
                } label: {
                    Label("删除", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(Theme.red)
            }
        }
        .card(padding: 14)
    }
}
