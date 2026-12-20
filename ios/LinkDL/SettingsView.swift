import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var downloads: DownloadManager
    @StateObject private var vault = CookieVault.shared

    @State private var filesCount = 0
    @State private var filesBytes: Int64 = 0
    @State private var showTraceback = false
    @State private var showLogin = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: $downloads.autoSavePhotos) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动保存到相册")
                            Text("视频下载完成后自动存入系统相册（仅 H.264 / H.265 的 MP4 视频）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(Theme.indigo)
                } header: {
                    Text("下载")
                }

                Section {
                    if store.pinging {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在检测解析内核…")
                                .foregroundStyle(.secondary)
                        }
                    } else if let info = store.pingInfo {
                        diagnosticRows(info)
                    } else if let error = store.pingError {
                        Label(error, systemImage: "xmark.octagon.fill")
                            .font(.footnote)
                            .foregroundStyle(Theme.red)
                    }
                    Button {
                        store.runPing()
                    } label: {
                        Label(store.pingInfo == nil && store.pingError == nil ? "运行诊断" : "重新检测", systemImage: "stethoscope")
                            .font(.subheadline.weight(.medium))
                    }
                    .disabled(store.pinging)
                    .tint(Theme.indigo)
                } header: {
                    Text("解析内核")
                } footer: {
                    Text("解析由内嵌的 Python 3.14 + yt-dlp 完成；保存的登录 Cookie 会在解析前写入临时 cookies.txt 交给 yt-dlp。下载、合并音视频与保存相册使用 iOS 原生框架。")
                }

                Section {
                    Button {
                        showLogin = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.badge.key.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color.white)
                                .frame(width: 34, height: 34)
                                .background(Theme.indigo)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("登录与 Cookie")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(vault.count > 0
                                     ? "已保存 \(vault.count) 条登录 Cookie"
                                     : "应用内登录，或导入电脑浏览器的 cookies.txt")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.tertiaryLabel)
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                } header: {
                    Text("账号")
                } footer: {
                    Text("抖音、YouTube、哔哩哔哩等平台需要登录才能查看的内容，可以先在这里保存登录状态再解析；应用内登录默认强制使用桌面版（PC）网页。Cookie 只保存在本机，不会上传。")
                }

                Section {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("下载目录")
                        Text("「文件」App → 我的 iPhone → 链接解析下载器 → Downloads")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("已占用空间", value: "\(filesCount) 个文件 · \(formatBytes(filesBytes))")
                    Button("刷新占用空间") {
                        refreshUsage()
                    }
                    .font(.subheadline.weight(.medium))
                    .tint(Theme.indigo)
                } header: {
                    Text("存储")
                }

                Section {
                    LabeledContent("版本", value: "1.0.6 (6)")
                    LabeledContent("开源协议", value: "GPL-3.0")
                    Link(destination: URL(string: "https://github.com/MoyerZhang-Claude/link-downloader")!) {
                        linkRow(title: "原项目", value: "MoyerZhang-Claude/link-downloader")
                    }
                    Link(destination: URL(string: "https://github.com/yiwusanba/Link-downloader-iOS")!) {
                        linkRow(title: "本项目源码", value: "yiwusanba/Link-downloader-iOS")
                    }
                } header: {
                    Text("关于")
                } footer: {
                    Text("本应用是 MoyerZhang-Claude/link-downloader 的 iOS 移植版本，遵循 GPL-3.0 协议开源。应用与任何视频平台无关，仅供学习与个人备份使用，请遵守版权法规与平台条款。")
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.groupedBackground.ignoresSafeArea())
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                refreshUsage()
                if store.pingInfo == nil && !store.pinging {
                    store.runPing()
                }
            }
            .sheet(isPresented: $showLogin) {
                LoginHubView()
            }
        }
    }

    private func linkRow(title: String, value: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            Text(value)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Image(systemName: "arrow.up.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.indigo)
        }
    }

    @ViewBuilder
    private func diagnosticRows(_ info: ParseResponse) -> some View {
        let ok = (info.ok ?? false) && info.ytDlp != nil
        HStack(spacing: 8) {
            Image(systemName: ok ? "checkmark.seal.fill" : "xmark.octagon.fill")
                .foregroundStyle(ok ? Theme.green : Theme.red)
            Text(ok ? "解析内核工作正常" : "解析内核异常")
                .font(.subheadline.weight(.semibold))
        }
        diagnosticRow("Python", info.python ?? "未知")
        diagnosticRow("yt-dlp", info.ytDlp ?? info.ytDlpError ?? "未加载")
        diagnosticRow("OpenSSL", info.openssl ?? "未知")
        diagnosticRow("可解析站点", info.extractors.map { "\($0) 个提取器" } ?? "未知")
        diagnosticRow("CA 证书", info.certifi != nil ? "已加载" : (info.certifiError ?? "未加载"))
        if let traceback = info.traceback, !traceback.isEmpty {
            DisclosureGroup("错误详情", isExpanded: $showTraceback) {
                Text(traceback)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.footnote)
        }
    }

    private func diagnosticRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
    }

    private func refreshUsage() {
        let usage = downloads.diskUsage()
        filesCount = usage.files
        filesBytes = usage.bytes
    }
}
