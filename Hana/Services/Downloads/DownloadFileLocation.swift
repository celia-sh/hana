import Foundation

/// Finds a downloaded file again after iOS moved the app's data container.
///
/// Records and the task state file keep absolute file URLs. iOS can give the
/// app a new container path when it is updated or reinstalled and moves the
/// files with it, so a saved path into the old container no longer exists even
/// though the file does. A file that was saved inside the default `HanaDownloads`
/// folder is looked up again at the same place under the current one.
nonisolated enum DownloadFileLocation {
    static let defaultDirectoryName = "HanaDownloads"

    static func defaultDirectoryURL(fileManager: FileManager = .default) -> URL? {
        try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        ).appending(path: defaultDirectoryName, directoryHint: .isDirectory)
    }

    /// The saved file URL if the file is there, or the same file under
    /// `directoryURL` if it was moved with the container; nil if neither exists.
    static func existingFileURL(
        for urlString: String,
        in directoryURL: URL? = defaultDirectoryURL(),
        fileManager: FileManager = .default
    ) -> URL? {
        guard let url = URL(string: urlString), url.isFileURL else { return nil }
        if fileManager.fileExists(atPath: url.path) {
            return url
        }
        guard let directoryURL,
              let relocated = relocatedURL(for: url, in: directoryURL),
              fileManager.fileExists(atPath: relocated.path) else {
            return nil
        }
        return relocated
    }

    /// The part of the path after the last `HanaDownloads` component, placed
    /// under `directoryURL`.
    static func relocatedURL(for url: URL, in directoryURL: URL) -> URL? {
        let components = url.pathComponents
        guard let index = components.lastIndex(of: defaultDirectoryName),
              index < components.count - 1 else {
            return nil
        }
        return components[(index + 1)...].reduce(directoryURL) { url, component in
            url.appending(path: component, directoryHint: .notDirectory)
        }
    }
}
