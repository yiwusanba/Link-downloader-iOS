import SwiftUI

struct DownloadsView: View {
    @EnvironmentObject private var downloads: DownloadManager

    private var activeTasks: [DownloadTask] { downloads.tasks.filter { $0.isActive } }
    private var finishedTasks: [DownloadTask] { downloads.tasks.filter { !$0.isActive } }

    var body: some View {
        NavigationStack {
            ScrollView {
                if downloads.tasks.isEmpty {
                    EmptyStateView(
                        icon: "arrow.down.circle",
                        title: "还没有下载任务",
                        message: "在「解析」页粘贴链接、选择格式后，下载任务会出现在这里。"
                    )
                    .padding(.top, 90)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        if !activeTasks.isEmpty {
                            GroupTitle(text: "进行中 · \(activeTasks.count)")
                                .padding(.horizontal, 4)
                            ForEach(activeTasks) { task in
                                DownloadRow(task: task)
                            }
                        }
                        if !finishedTasks.isEmpty {
                            HStack {
                                GroupTitle(text: "已完成 / 已结束 · \(finishedTasks.count)")
                                Spacer()
                                Button("清除已结束") {
                                    downloads.clearFinished()
                                }
                                .font(.footnote.weight(.medium))
                                .tint(Theme.indigo)
                            }
                            .padding(.horizontal, 4)
                            ForEach(finishedTasks) { task in
                                DownloadRow(task: task)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
            }
            .background(Color.groupedBackground.ignoresSafeArea())
            .navigationTitle("下载")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - 单条下载任务

struct DownloadRow: View {
    let task: DownloadTask
    @EnvironmentObject private var downloads: DownloadManager

    private var outputExt: String {
        if task.format.isMerge { return "mp4" }
        let ext = task.format.ext.lowercased()
        if !ext.isEmpty { return ext }
        return task.format.isAudio ? "m4a" : "mp4"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                stateIcon
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        TagView(text: task.qualityLabel, color: Theme.indigo)
                        if task.format.isMerge {
                            TagView(text: "自动合并", color: Theme.violet)
                        }
                        if task.format.isAudio {
                            TagView(text: "仅音频", color: Theme.green)
                        }
                        Text(outputExt.uppercased())
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }

            switch task.state {
            case .queued, .downloading, .merging:
                activeBody
            case .completed:
                completedBody
            case .failed, .cancelled:
                endedBody
            }
        }
        .card(padding: 14)
    }

    @ViewBuilder
    private var stateIcon: some View {
        switch task.state {
        case .queued:
            Image(systemName: "clock")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 26)
        case .downloading:
            Image(systemName: "arrow.down.circle.fill")
                .font(.title3)
                .foregroundStyle(Theme.indigo)
                .frame(width: 26)
        case .merging:
            Image(systemName: "arrow.triangle.merge")
                .font(.title3)
                .foregroundStyle(Theme.violet)
                .frame(width: 26)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(Theme.green)
                .frame(width: 26)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(Theme.red)
                .frame(width: 26)
        case .cancelled:
            Image(systemName: "slash.circle.fill")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 26)
        }
    }

    private var activeBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: min(max(task.progress, 0), 1))
                .tint(task.state == .merging ? Theme.violet : Theme.indigo)
            HStack(spacing: 6) {
                Text(progressLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                Text("\(Int((task.progress * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                if let eta = task.estimatedRemainingSeconds {
                    Label("预计剩余 \(formatRemainingTime(eta))", systemImage: "clock")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                Button(role: .destructive) {
                    downloads.cancel(id: task.id)
                } label: {
                    Label("取消", systemImage: "xmark")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(Theme.red)
                .disabled(task.state == .merging)
            }
        }
    }

    private var progressLine: String {
        var parts: [String] = [task.stageText]
        if task.state == .downloading {
            if task.totalBytes > 0 {
                parts.append("\(formatBytes(task.receivedBytes)) / \(formatBytes(task.totalBytes))")
            } else if task.receivedBytes > 0 {
                parts.append(formatBytes(task.receivedBytes))
            }
            if task.speed > 0 {
                parts.append(formatSpeed(task.speed))
            }
        }
        return parts.joined(separator: " · ")
    }

    private var completedBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("已保存到本机 · \(formatBytes(task.totalBytes > 0 ? task.totalBytes : task.receivedBytes))")
                .font(.caption)
                .foregroundStyle(.secondary)
            photoStatusLine
            actionButtons
        }
    }

    @ViewBuilder
    private var photoStatusLine: some View {
        switch task.photoState {
        case .saved:
            Label("已保存到系统相册", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(Theme.green)
        case .saving:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("正在保存到相册…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .failed(let message):
            Label("存相册失败：\(message)", systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(Theme.amber)
                .fixedSize(horizontal: false, vertical: true)
        case .idle:
            if task.canSaveToPhotos {
                Text("未保存到相册，可点击下方按钮手动保存")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if task.format.isAudio {
                Text("音频文件不会保存到相册，可在「文件」App 中查看")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var endedBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            if task.state == .failed, let message = task.errorMessage, !message.isEmpty {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Theme.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if task.state == .cancelled {
                Text("已取消下载")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            actionButtons
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        HStack(spacing: 8) {
            switch task.state {
            case .completed:
                if task.canSaveToPhotos && task.photoState != .saved && task.photoState != .saving {
                    Button {
                        downloads.saveToPhotos(id: task.id)
                    } label: {
                        Label("保存到相册", systemImage: "photo")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(Theme.indigo)
                }
                if let path = task.localPath, !path.isEmpty {
                    ShareLink(item: URL(fileURLWithPath: path)) {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(Theme.indigo)
                }
                Button(role: .destructive) {
                    downloads.remove(id: task.id)
                } label: {
                    Label("移除", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(Theme.red)
            case .failed, .cancelled:
                Button {
                    downloads.retry(id: task.id)
                } label: {
                    Label("重试", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(Theme.indigo)
                Button(role: .destructive) {
                    downloads.remove(id: task.id)
                } label: {
                    Label("移除", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(Theme.red)
            case .queued, .downloading, .merging:
                EmptyView()
            }
        }
    }
}
