import Foundation
import Observation

nonisolated final class DownloadDirectoryAccess {
    private let stopAccessing: () -> Void
    private var isActive = true

    init(stopAccessing: @escaping () -> Void) {
        self.stopAccessing = stopAccessing
    }

    func invalidate() {
        guard isActive else { return }
        isActive = false
        stopAccessing()
    }

    deinit {
        invalidate()
    }
}

nonisolated struct DownloadFileStore {
    let fileManager: FileManager
    private let externalDirectoryResolver: () throws -> URL?
    private let defaultDownloadsRootURLOverride: ((Bool) throws -> URL)?
    private let startAccessingExternalDirectory: (URL) -> Bool
    private let stopAccessingExternalDirectory: (URL) -> Void

    init(
        fileManager: FileManager = .default,
        externalDirectoryResolver: @escaping () throws -> URL? = {
            try DownloadDirectoryPreference.resolvedExternalDirectory()
        },
        defaultDownloadsRootURL: ((Bool) throws -> URL)? = nil,
        startAccessingExternalDirectory: @escaping (URL) -> Bool = {
            $0.startAccessingSecurityScopedResource()
        },
        stopAccessingExternalDirectory: @escaping (URL) -> Void = {
            $0.stopAccessingSecurityScopedResource()
        }
    ) {
        self.fileManager = fileManager
        self.externalDirectoryResolver = externalDirectoryResolver
        self.defaultDownloadsRootURLOverride = defaultDownloadsRootURL
        self.startAccessingExternalDirectory = startAccessingExternalDirectory
        self.stopAccessingExternalDirectory = stopAccessingExternalDirectory
    }

    func moveDownloadedFile(
        from temporaryURL: URL,
        response: HTTPURLResponse,
        request: DownloadRequest
    ) throws -> DownloadedFile {
        try withDownloadsRootURL(create: true) { downloadsURL in
            let destinationURL = try destinationURL(for: request, response: response, downloadsURL: downloadsURL)
            let folderURL = destinationURL.deletingLastPathComponent()
            try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: destinationURL.path) {
                try fileManager.removeItem(at: destinationURL)
            }
            try fileManager.moveItem(at: temporaryURL, to: destinationURL)

            let values = try? destinationURL.resourceValues(forKeys: [.fileSizeKey])
            let byteCount = values?.fileSize.map(Int64.init)
            try writeManifest(for: request, fileURL: destinationURL, byteCount: byteCount)
            return DownloadedFile(fileURL: destinationURL, byteCount: byteCount)
        }
    }

    func localDownloads() throws -> [LocalDownload] {
        try withDownloadsRootURL(create: false) { downloadsURL in
            guard fileManager.fileExists(atPath: downloadsURL.path) else {
                return []
            }

            let videoFolders = try fileManager.contentsOfDirectory(
                at: downloadsURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )

            var files = [LocalDownload]()
            for folderURL in videoFolders {
                let values = try? folderURL.resourceValues(forKeys: [.isDirectoryKey])
                guard values?.isDirectory == true else { continue }
                let videoCode = folderURL.lastPathComponent
                let manifest = try? readManifest(in: folderURL)
                let metadataByFileName = Dictionary(
                    uniqueKeysWithValues: (manifest?.items ?? []).map { ($0.fileName, $0) }
                )
                let fileURLs = try fileManager.contentsOfDirectory(
                    at: folderURL,
                    includingPropertiesForKeys: [.fileSizeKey],
                    options: [.skipsHiddenFiles]
                )
                for fileURL in fileURLs where Self.videoFileExtensions.contains(fileURL.pathExtension.lowercased()) {
                    let fileValues = try? fileURL.resourceValues(forKeys: [.fileSizeKey])
                    let metadata = metadataByFileName[fileURL.lastPathComponent]
                    files.append(LocalDownload(
                        videoCode: videoCode,
                        title: manifest?.title,
                        coverURLString: manifest?.coverURLString,
                        quality: metadata?.quality ?? fileURL.deletingPathExtension().lastPathComponent,
                        sourceURLString: metadata?.sourceURLString,
                        fileURL: fileURL,
                        byteCount: metadata?.byteCount ?? fileValues?.fileSize.map(Int64.init),
                        completedAt: metadata?.completedAt
                    ))
                }
            }

            return files.sorted {
                if $0.videoCode == $1.videoCode {
                    return $0.quality > $1.quality
                }
                return $0.videoCode > $1.videoCode
            }
        }
    }

    func beginExternalDirectoryAccess() throws -> DownloadDirectoryAccess? {
        guard let externalURL = try externalDirectoryResolver() else {
            return nil
        }
        guard startAccessingExternalDirectory(externalURL) else {
            throw DownloadDirectoryError.accessDenied
        }
        return DownloadDirectoryAccess {
            stopAccessingExternalDirectory(externalURL)
        }
    }

    func deleteLocalDownload(fileURL: URL) throws {
        try withDownloadFileAccess(fileURL: fileURL) {
            let folderURL = fileURL.deletingLastPathComponent()
            if fileManager.fileExists(atPath: fileURL.path) {
                try fileManager.removeItem(at: fileURL)
            }

            if var manifest = try? readManifest(in: folderURL) {
                manifest.items.removeAll { $0.fileName == fileURL.lastPathComponent }
                if manifest.items.isEmpty {
                    try? fileManager.removeItem(at: manifestURL(in: folderURL))
                } else {
                    try writeManifest(manifest, in: folderURL)
                }
            }

            let remaining = (try? fileManager.contentsOfDirectory(
                at: folderURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []
            let hasRemainingVideo = remaining.contains { Self.videoFileExtensions.contains($0.pathExtension.lowercased()) }
            if !hasRemainingVideo {
                try? fileManager.removeItem(at: folderURL)
            }
        }
    }

    func exportDefaultDownloadsToExternalDirectory() throws -> Int {
        guard let externalURL = try externalDirectoryResolver() else {
            throw DownloadDirectoryError.directoryNotConfigured
        }
        let sourceURL = try defaultDownloadsRootURL(create: false)
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            return 0
        }
        return try withExternalDirectoryAccess(externalURL) {
            let destinationURL = externalURL.appending(path: "HanaDownloads", directoryHint: .isDirectory)
            guard sourceURL.standardizedFileURL != destinationURL.standardizedFileURL else {
                return 0
            }
            return try copyDirectoryContents(from: sourceURL, to: destinationURL)
        }
    }

    func importExternalDownloadsToDefaultDirectory() throws -> Int {
        guard let externalURL = try externalDirectoryResolver() else {
            throw DownloadDirectoryError.directoryNotConfigured
        }
        return try withExternalDirectoryAccess(externalURL) {
            let sourceURL = externalURL.appending(path: "HanaDownloads", directoryHint: .isDirectory)
            guard fileManager.fileExists(atPath: sourceURL.path) else {
                return 0
            }
            let destinationURL = try defaultDownloadsRootURL(create: true)
            return try copyDirectoryContents(from: sourceURL, to: destinationURL)
        }
    }

    private func destinationURL(
        for request: DownloadRequest,
        response: HTTPURLResponse,
        downloadsURL: URL
    ) throws -> URL {
        let videoFolderURL = downloadsURL.appending(path: request.videoCode, directoryHint: .isDirectory)
        let fileName = "\(safeFileName(request.quality)).\(fileExtension(for: request, response: response))"
        return videoFolderURL.appending(path: fileName, directoryHint: .notDirectory)
    }

    private func withDownloadsRootURL<T>(create: Bool, _ body: (URL) throws -> T) throws -> T {
        if let externalURL = try externalDirectoryResolver() {
            return try withExternalDirectoryAccess(externalURL) {
                let downloadsURL = externalURL.appending(path: "HanaDownloads", directoryHint: .isDirectory)
                if create {
                    try fileManager.createDirectory(at: downloadsURL, withIntermediateDirectories: true)
                }
                return try body(downloadsURL)
            }
        }

        let downloadsURL = try defaultDownloadsRootURL(create: create)
        return try body(downloadsURL)
    }

    private func withDownloadFileAccess<T>(fileURL: URL, _ body: () throws -> T) throws -> T {
        let defaultDownloadsURL = try defaultDownloadsRootURL(create: false)
        if isDescendant(fileURL, of: defaultDownloadsURL) {
            return try body()
        }

        guard let externalURL = try externalDirectoryResolver() else {
            return try body()
        }
        let externalDownloadsURL = externalURL.appending(path: "HanaDownloads", directoryHint: .isDirectory)
        guard isDescendant(fileURL, of: externalDownloadsURL) else {
            return try body()
        }
        return try withExternalDirectoryAccess(externalURL, body)
    }

    private func isDescendant(_ fileURL: URL, of directoryURL: URL) -> Bool {
        let fileComponents = fileURL.standardizedFileURL.pathComponents
        let directoryComponents = directoryURL.standardizedFileURL.pathComponents
        guard fileComponents.count > directoryComponents.count else { return false }
        return fileComponents.prefix(directoryComponents.count).elementsEqual(directoryComponents)
    }

    private func withExternalDirectoryAccess<T>(_ url: URL, _ body: () throws -> T) throws -> T {
        guard startAccessingExternalDirectory(url) else {
            throw DownloadDirectoryError.accessDenied
        }
        defer { stopAccessingExternalDirectory(url) }
        return try body()
    }

    private func defaultDownloadsRootURL(create: Bool) throws -> URL {
        if let defaultDownloadsRootURLOverride {
            return try defaultDownloadsRootURLOverride(create)
        }
        let rootURL = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: create
        )
        return rootURL.appending(path: "HanaDownloads", directoryHint: .isDirectory)
    }

    private func copyDirectoryContents(from sourceURL: URL, to destinationURL: URL) throws -> Int {
        try fileManager.createDirectory(at: destinationURL, withIntermediateDirectories: true)
        let entries = try fileManager.contentsOfDirectory(
            at: sourceURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        var copiedCount = 0
        for sourceEntry in entries {
            let destinationEntry = destinationURL.appendingPathComponent(sourceEntry.lastPathComponent)
            if fileManager.fileExists(atPath: destinationEntry.path) {
                try fileManager.removeItem(at: destinationEntry)
            }
            try fileManager.copyItem(at: sourceEntry, to: destinationEntry)
            copiedCount += try countVideoFiles(in: destinationEntry)
        }
        return copiedCount
    }

    private func countVideoFiles(in url: URL) throws -> Int {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
        guard values?.isDirectory == true else {
            return Self.videoFileExtensions.contains(url.pathExtension.lowercased()) ? 1 : 0
        }

        let entries = try fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        return try entries.reduce(0) { total, entry in
            try total + countVideoFiles(in: entry)
        }
    }

    private func fileExtension(
        for request: DownloadRequest,
        response: HTTPURLResponse
    ) -> String {
        let pathExtension = request.mediaURL.pathExtension
        if !pathExtension.isEmpty {
            return pathExtension
        }

        guard let mimeType = response.mimeType?.lowercased() else {
            return "mp4"
        }
        if mimeType.contains("mpegurl") {
            return "m3u8"
        }
        if let subtype = mimeType.split(separator: "/").last, !subtype.isEmpty {
            return String(subtype)
        }
        return "mp4"
    }

    private func writeManifest(
        for request: DownloadRequest,
        fileURL: URL,
        byteCount: Int64?
    ) throws {
        let folderURL = fileURL.deletingLastPathComponent()
        var manifest = (try? readManifest(in: folderURL)) ?? DownloadManifest(
            videoCode: request.videoCode,
            title: request.title,
            coverURLString: request.coverURLString,
            items: []
        )
        manifest.videoCode = request.videoCode
        manifest.title = request.title
        manifest.coverURLString = request.coverURLString

        let item = DownloadManifestItem(
            quality: request.quality,
            sourceURLString: request.mediaURL.absoluteString,
            fileName: fileURL.lastPathComponent,
            byteCount: byteCount,
            completedAt: .now
        )
        manifest.items.removeAll { $0.fileName == item.fileName || $0.quality == item.quality }
        manifest.items.append(item)
        manifest.items.sort { $0.quality > $1.quality }

        try writeManifest(manifest, in: folderURL)
    }

    private func readManifest(in folderURL: URL) throws -> DownloadManifest {
        let data = try Data(contentsOf: manifestURL(in: folderURL))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(DownloadManifest.self, from: data)
    }

    private func writeManifest(_ manifest: DownloadManifest, in folderURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(manifest)
        try data.write(to: manifestURL(in: folderURL), options: .atomic)
    }

    private func manifestURL(in folderURL: URL) -> URL {
        folderURL.appending(path: "info.json", directoryHint: .notDirectory)
    }

    private func safeFileName(_ value: String) -> String {
        let invalidCharacters = CharacterSet(charactersIn: "/\\?%*|\"<>:")
            .union(.newlines)
            .union(.controlCharacters)
        let parts = value.components(separatedBy: invalidCharacters)
        let fileName = parts.joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return fileName.isEmpty ? "video" : fileName
    }

    private static let videoFileExtensions: Set<String> = [
        "mp4", "m4v", "mov", "m3u8", "ts"
    ]
}
