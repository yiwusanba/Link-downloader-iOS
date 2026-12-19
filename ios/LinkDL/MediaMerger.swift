import Foundation
import AVFoundation

enum MergeError: LocalizedError {
    case noVideoTrack
    case noAudioTrack
    case invalidDuration
    case exportUnavailable
    case exportFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .noVideoTrack:
            return "读不到视频画面（编码格式可能不受系统支持）"
        case .noAudioTrack:
            return "读不到音频"
        case .invalidDuration:
            return "视频时长无效"
        case .exportUnavailable:
            return "系统无法创建导出任务"
        case .exportFailed(let message):
            return message
        case .cancelled:
            return "合并被取消"
        }
    }
}

/// 用系统 AVFoundation 把「只有画面的 MP4 / MOV」和「只有声音的 M4A / AAC」合成一个 MP4。
/// 先尝试 passthrough（不重新编码，速度快），失败再退回最高质量重新编码。
enum MediaMerger {
    static func merge(videoURL: URL, audioURL: URL, outputURL: URL) async throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: videoURL.path) else { throw MergeError.noVideoTrack }
        guard fileManager.fileExists(atPath: audioURL.path) else { throw MergeError.noAudioTrack }

        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: audioURL)

        let videoTracks = videoAsset.tracks(withMediaType: .video)
        guard let sourceVideo = videoTracks.first else { throw MergeError.noVideoTrack }
        let audioTracks = audioAsset.tracks(withMediaType: .audio)
        guard let sourceAudio = audioTracks.first else { throw MergeError.noAudioTrack }

        let videoDuration = videoAsset.duration
        let audioDuration = audioAsset.duration
        guard videoDuration.isValid, CMTimeGetSeconds(videoDuration) > 0.01 else { throw MergeError.invalidDuration }

        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw MergeError.exportUnavailable }
        try videoTrack.insertTimeRange(CMTimeRange(start: .zero, duration: videoDuration), of: sourceVideo, at: .zero)
        videoTrack.preferredTransform = sourceVideo.preferredTransform

        if let audioTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) {
            let audioOk = audioDuration.isValid && CMTimeGetSeconds(audioDuration) > 0.01
            let duration = audioOk ? CMTimeMinimum(videoDuration, audioDuration) : videoDuration
            do {
                try audioTrack.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: sourceAudio, at: .zero)
            } catch {
                // 音频插不进去时保留纯画面，至少还能看
            }
        }

        var lastError: Error = MergeError.exportFailed("未知错误")
        let presets = [AVAssetExportPresetPassthrough, AVAssetExportPresetHighestQuality]
        for preset in presets {
            guard let session = AVAssetExportSession(asset: composition, presetName: preset) else {
                lastError = MergeError.exportUnavailable
                continue
            }
            if fileManager.fileExists(atPath: outputURL.path) {
                try? fileManager.removeItem(at: outputURL)
            }
            session.outputURL = outputURL
            session.outputFileType = .mp4
            session.shouldOptimizeForNetworkUse = true
            do {
                try await runExport(session)
                if fileManager.fileExists(atPath: outputURL.path) {
                    let size = (try? fileManager.attributesOfItem(atPath: outputURL.path)[.size] as? NSNumber)?.int64Value ?? 0
                    if size > 0 { return }
                }
                lastError = MergeError.exportFailed("导出完成但没有生成文件")
            } catch {
                lastError = error
                if fileManager.fileExists(atPath: outputURL.path) {
                    try? fileManager.removeItem(at: outputURL)
                }
            }
        }
        throw lastError
    }

    private static func runExport(_ session: AVAssetExportSession) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            session.exportAsynchronously {
                switch session.status {
                case .completed:
                    continuation.resume()
                case .cancelled:
                    continuation.resume(throwing: MergeError.cancelled)
                default:
                    let message = session.error?.localizedDescription ?? "系统导出失败（状态 \(session.status.rawValue)）"
                    continuation.resume(throwing: MergeError.exportFailed(message))
                }
            }
        }
    }
}
