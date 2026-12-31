import Foundation

actor BackupCodec {
    static let shared = BackupCodec()

    func encode(_ archive: BackupArchive) throws -> Data {
        try BackupArchive.encode(archive)
    }

    func readArchive(from url: URL) throws -> BackupArchive {
        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return try BackupArchive.decode(Data(contentsOf: url))
    }
}
