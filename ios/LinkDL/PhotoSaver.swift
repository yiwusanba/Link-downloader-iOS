import AVFoundation
import Photos
import UIKit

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

    /// 把本地图片（常见为抖音图文的 WebP）保存到系统相册（只申请「添加」权限）。
    /// WebP 等格式会先解码转成 JPEG 再写入，保证相册 App 兼容。
    static func savePhoto(at url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw PhotoSaveError.denied
        }
        let readyURL = try photoReadyURL(for: url)
        defer {
            if readyURL != url {
                try? FileManager.default.removeItem(at: readyURL)
            }
        }
        let filename = url.deletingPathExtension().lastPathComponent + "." + readyURL.pathExtension
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = filename
                request.addResource(with: .photo, fileURL: readyURL, options: options)
            }, completionHandler: { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: PhotoSaveError.failed(error?.localizedDescription ?? "写入相册失败"))
                }
            })
        }
    }

    /// 相册原生支持的格式直接返回；WebP 等先解码并转成 JPEG 写到临时文件。
    private static func photoReadyURL(for url: URL) throws -> URL {
        let ext = url.pathExtension.lowercased()
        if ext == "jpg" || ext == "jpeg" || ext == "png" || ext == "heic" {
            return url
        }
        guard let data = try? Data(contentsOf: url),
              let image = UIImage(data: data),
              let jpeg = image.jpegData(compressionQuality: 0.95) else {
            throw PhotoSaveError.failed("图片解码失败，无法保存到相册")
        }
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("linkdl-photo-\(UUID().uuidString).jpg")
        try jpeg.write(to: temp, options: .atomic)
        return temp
    }
}
