import Foundation
import CryptoKit
import SBV2CoreML

/// 共通モデル（BERT・Open JTalk 辞書）の版。
enum CommonModelVariant: String, CaseIterable, Identifiable, Sendable {
    case float32
    case int8

    var id: String { rawValue }

    private static let base = "https://huggingface.co/AILogDev/sbv2-coreml-common/resolve/973d6e239af305f0d78a8bf30c6af5093c0fd47d"

    var manifestURL: URL { URL(string: "\(Self.base)/\(rawValue)/download.json")! }
    var folderName: String { "sbv2-coreml-common-\(rawValue)" }
    var label: String {
        switch self {
        case .float32: return "FP32（約1.5 GB・準備が速い）"
        case .int8: return "INT8（約0.5 GB・容量が小さい）"
        }
    }
}

/// 声モデル（JVNV F1 JP-Extra）。
enum VoiceModel {
    static let manifestURL = URL(string: "https://huggingface.co/AILogDev/sbv2-coreml-jvnv-f1-jp/resolve/17faac326f120b171170f10807bb26b0da8257d9/download.json")!
    static let folderName = "sbv2-coreml-jvnv-f1-jp"
}

/// 端末内のモデル置き場。
struct ModelStore {
    let root: URL

    static var defaultRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #if os(macOS)
        return base.appendingPathComponent("jp.co.sholab.aiconversation/Models", isDirectory: true)
        #else
        return base.appendingPathComponent("Models", isDirectory: true)
        #endif
    }

    init(root: URL = ModelStore.defaultRoot) {
        self.root = root
    }

    func commonFolder(_ variant: CommonModelVariant) -> URL { root.appendingPathComponent(variant.folderName) }
    var voiceFolder: URL { root.appendingPathComponent(VoiceModel.folderName) }

    func isCommonInstalled(_ variant: CommonModelVariant) -> Bool {
        let folder = commonFolder(variant)
        return ["bert/vocab.txt", "bert/coreml_blocks", "dictionary/sys.dic", "checksums.json"].allSatisfy {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
    }

    var isVoiceInstalled: Bool {
        ["config.json", "style_vectors.npy", "coreml_voice/voice_shared.mlpackage", "checksums.json"].allSatisfy {
            FileManager.default.fileExists(atPath: voiceFolder.appendingPathComponent($0).path)
        }
    }

    func paths(_ variant: CommonModelVariant) -> ModelPaths {
        let common = commonFolder(variant)
        return ModelPaths(bert: common.appendingPathComponent("bert"),
                          voice: voiceFolder,
                          dictionary: common.appendingPathComponent("dictionary"))
    }

    /// 途中で止まったダウンロードの残りを消す。
    func removeStaleDownloads() {
        guard let items = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for item in items where item.lastPathComponent.hasPrefix(".download-") {
            try? FileManager.default.removeItem(at: item)
        }
    }

    func prepareRoot() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = root
        try? url.setResourceValues(values)
    }

    /// 配布元の download.json に従ってモデルを取得し、サイズと SHA-256 を確かめてから置く。
    /// `progress` には取得済みバイト数と合計バイト数を渡す。
    func install(manifestURL: URL, into destination: URL,
                 progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        try prepareRoot()
        let (data, response) = try await URLSession.shared.data(from: manifestURL)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw SBV2Error.invalidModel("モデルの一覧（download.json）を取得できませんでした。")
        }
        let manifest = try JSONDecoder().decode(DownloadManifest.self, from: data)
        let total = manifest.files.reduce(Int64(0)) { $0 + $1.bytes }
        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path) {
            try manager.removeItem(at: destination)
        }
        let stage = root.appendingPathComponent(".download-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: stage) }

        var completed: Int64 = 0
        progress(0, total)
        for entry in manifest.files {
            try Task.checkCancellation()
            guard !entry.path.contains(".."), !entry.path.hasPrefix("/") else {
                throw SBV2Error.invalidModel("不正なファイル名：\(entry.path)")
            }
            let remote = manifestURL.deletingLastPathComponent().appendingPathComponent(entry.path)
            let output = stage.appendingPathComponent(entry.path)
            try manager.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
            let done = completed
            try await FileDownload.fetch(remote, to: output) { written in
                progress(done + min(written, entry.bytes), total)
            }
            let size = (try output.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? -1
            guard Int64(size) == entry.bytes, try Self.sha256(of: output) == entry.sha256 else {
                throw SBV2Error.invalidModel("ダウンロードしたファイルが壊れています：\(entry.path)")
            }
            completed += entry.bytes
            progress(completed, total)
        }
        try manager.moveItem(at: stage, to: destination)
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var digest = SHA256()
        while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            digest.update(data: chunk)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// 1 ファイルをダウンロードし、書き込んだバイト数を逐次知らせる。
final class FileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let onProgress: @Sendable (Int64) -> Void
    private var continuation: CheckedContinuation<Void, Error>?
    private var moveError: Error?
    private let lock = NSLock()

    private init(destination: URL, onProgress: @escaping @Sendable (Int64) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    static func fetch(_ url: URL, to destination: URL, progress: @escaping @Sendable (Int64) -> Void) async throws {
        let download = FileDownload(destination: destination, onProgress: progress)
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        let session = URLSession(configuration: configuration, delegate: download, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                download.lock.withLock { download.continuation = continuation }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        onProgress(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // この関数を抜けると一時ファイルが消えるので、ここで移す。
        do {
            guard let http = downloadTask.response as? HTTPURLResponse, http.statusCode == 200 else {
                throw SBV2Error.invalidModel("ダウンロードに失敗しました（\((downloadTask.response as? HTTPURLResponse)?.statusCode ?? -1)）")
            }
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            lock.withLock { moveError = error }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let continuation: CheckedContinuation<Void, Error>? = lock.withLock {
            defer { self.continuation = nil }
            return self.continuation
        }
        if let error = error ?? lock.withLock({ moveError }) {
            continuation?.resume(throwing: error)
        } else {
            continuation?.resume()
        }
    }
}
