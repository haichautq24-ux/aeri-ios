import Foundation
import Observation

@Observable
@MainActor
final class DownloadManager {
    static let shared = DownloadManager()

    private(set) var downloads: [DownloadedTrack] = []
    private(set) var activeProgress: [String: Double] = [:]
    var lastError: String?

    private let fileManager = FileManager.default
    private let downloadsDir: URL
    private let indexURL: URL

    init() {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let baseDir = appSupport.appendingPathComponent("Aeri", isDirectory: true)
        self.downloadsDir = baseDir.appendingPathComponent("Downloads", isDirectory: true)
        self.indexURL = baseDir.appendingPathComponent("downloads.json")
        try? fileManager.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        loadIndex()
    }

    func isDownloaded(_ videoId: String) -> Bool {
        localFileURL(for: videoId) != nil
    }

    func isDownloading(_ videoId: String) -> Bool {
        activeProgress[videoId] != nil
    }

    func localFileURL(for videoId: String) -> URL? {
        guard let item = downloads.first(where: { $0.track.id == videoId }) else { return nil }
        let url = downloadsDir.appendingPathComponent(item.fileName)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    var totalStorageBytes: Int64 {
        downloads.reduce(0) { $0 + $1.fileSizeBytes }
    }

    func download(track: Track) async {
        guard !isDownloaded(track.id), activeProgress[track.id] == nil else { return }
        activeProgress[track.id] = 0.05
        lastError = nil

        do {
            let streamVideoId: String
            if SpotifyClient.isSpotifyId(track.id) {
                streamVideoId = try await SpotifyClient.shared.resolveAudioVideoId(for: track)
            } else {
                streamVideoId = track.id
            }
            let source = try await InnerTubeClient.shared.resolveDownloadableAAC(videoId: streamVideoId)
            var request = URLRequest(url: source.url)
            request.setValue(source.userAgent, forHTTPHeaderField: "User-Agent")

            activeProgress[track.id] = 0.25
            let (tempURL, response) = try await URLSession.shared.download(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                throw InnerTubeError.httpError(status: status, message: "Audio download failed")
            }

            let safeBase = track.id.replacingOccurrences(of: ":", with: "_")
            let fileName = "\(safeBase).m4a"
            let destination = downloadsDir.appendingPathComponent(fileName)
            if fileManager.fileExists(atPath: destination.path) {
                try? fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(at: tempURL, to: destination)

            let attrs = try? fileManager.attributesOfItem(atPath: destination.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

            let entry = DownloadedTrack(
                track: track,
                fileName: fileName,
                fileSizeBytes: size,
                downloadedAt: Date()
            )
            downloads.removeAll { $0.track.id == track.id }
            downloads.insert(entry, at: 0)
            saveIndex()
            activeProgress.removeValue(forKey: track.id)
        } catch {
            activeProgress.removeValue(forKey: track.id)
            lastError = error.localizedDescription
        }
    }

    func removeDownload(videoId: String) {
        if let item = downloads.first(where: { $0.track.id == videoId }) {
            let url = downloadsDir.appendingPathComponent(item.fileName)
            try? fileManager.removeItem(at: url)
        }
        downloads.removeAll { $0.track.id == videoId }
        saveIndex()
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([DownloadedTrack].self, from: data) else {
            return
        }
        downloads = decoded.filter {
            fileManager.fileExists(atPath: downloadsDir.appendingPathComponent($0.fileName).path)
        }
    }

    private func saveIndex() {
        guard let data = try? JSONEncoder().encode(downloads) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }
}
