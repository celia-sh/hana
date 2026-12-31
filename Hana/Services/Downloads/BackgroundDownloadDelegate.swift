import Foundation
import Observation

final class BackgroundDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private weak var client: DownloadClient?
    private let fileStore: DownloadFileStore

    init(client: DownloadClient, fileStore: DownloadFileStore) {
        self.client = client
        self.fileStore = fileStore
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let request = DownloadClient.request(from: downloadTask),
              totalBytesExpectedToWrite > 0 else {
            return
        }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor [weak client] in
            client?.updateProgress(
                requestID: request.id,
                taskIdentifier: downloadTask.taskIdentifier,
                fraction: fraction,
                downloadedByteCount: totalBytesWritten,
                expectedByteCount: totalBytesExpectedToWrite
            )
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didResumeAtOffset fileOffset: Int64,
        expectedTotalBytes: Int64
    ) {
        guard let request = DownloadClient.request(from: downloadTask) else {
            return
        }
        Task { @MainActor [weak client] in
            client?.updateResumedProgress(
                requestID: request.id,
                taskIdentifier: downloadTask.taskIdentifier,
                fileOffset: fileOffset,
                expectedByteCount: expectedTotalBytes
            )
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let request = DownloadClient.request(from: downloadTask),
              let response = downloadTask.response as? HTTPURLResponse else {
            Task { @MainActor [weak client] in
                client?.completeTask(
                    taskIdentifier: downloadTask.taskIdentifier,
                    requestID: nil,
                    error: NetworkError.invalidResponse
                )
            }
            return
        }

        do {
            guard (200..<300).contains(response.statusCode) else {
                throw NetworkError.httpStatus(response.statusCode, request.mediaURL)
            }
            let file = try fileStore.moveDownloadedFile(
                from: location,
                response: response,
                request: request
            )
            Task { @MainActor [weak client] in
                client?.completeTask(
                    taskIdentifier: downloadTask.taskIdentifier,
                    request: request,
                    file: file
                )
            }
        } catch {
            Task { @MainActor [weak client] in
                client?.completeTask(
                    taskIdentifier: downloadTask.taskIdentifier,
                    requestID: request.id,
                    error: error
                )
            }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        let requestID = DownloadClient.request(from: task)?.id
        guard let error else {
            Task { @MainActor [weak client] in
                client?.completeTask(
                    taskIdentifier: task.taskIdentifier,
                    requestID: requestID,
                    error: nil
                )
            }
            return
        }

        Task { @MainActor [weak client] in
            client?.completeTask(
                taskIdentifier: task.taskIdentifier,
                requestID: requestID,
                error: error
            )
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            DownloadClient.finishBackgroundEvents(identifier: session.configuration.identifier ?? "")
        }
    }
}
