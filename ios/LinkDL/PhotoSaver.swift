import AVFoundation
import Photos

enum PhotoSaveError: LocalizedError {
    case denied
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .denied:
            return "没有相册写入权限。请到系统「设置 → 隐私与安全性 → 照片」里允许「链接解析下载器」添加照片"
        case .failed(let message):
            return message
        }
    }
}

enum PhotoSaver {
    /// 把本地视频保存到系统相册（只申请「添加」权限）。
    static func saveVideo(at url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw PhotoSaveError.denied
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = url.lastPathComponent
                request.addResource(with: .video, fileURL: url, options: options)
            }, completionHandler: { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: PhotoSaveError.failed(error?.localizedDescription ?? "写入相册失败"))
                }
            })
        }
    }
}
