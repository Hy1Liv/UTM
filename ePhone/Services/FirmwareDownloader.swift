//
//  FirmwareDownloader.swift
//  ePhone
//
//  URLSession download task with live byte, percentage and MB/s reporting.
//

import Foundation

enum DownloadError: LocalizedError {
    case cancelled
    case invalidURL(String)
    case httpStatus(Int)
    case sourcePage(String)
    case emptyFile
    case cannotStore(String)

    var errorDescription: String? {
        switch self {
        case .cancelled:
            return "The download was cancelled."
        case .invalidURL(let value):
            return "The download link is not valid: \(value)"
        case .httpStatus(let code):
            return "The server answered with HTTP \(code)."
        case .sourcePage(let host):
            return "This link opens a web page (\(host)), not a firmware file. Paste a direct link to the .zip, .xz, .img or .tar.gz file."
        case .emptyFile:
            return "The downloaded file is empty."
        case .cannotStore(let detail):
            return "Cannot store the firmware: \(detail)"
        }
    }
}

final class FirmwareDownloader: NSObject, URLSessionDownloadDelegate {
    typealias ProgressHandler = (_ received: Int64, _ expected: Int64, _ bytesPerSecond: Double) -> Void

    private var session: URLSession?
    private var destinationURL: URL?
    private var progressHandler: ProgressHandler?
    private var completionHandler: ((Result<URL, Error>) -> Void)?
    private var finished = false
    private let lock = NSLock()

    private var sampleTime = CFAbsoluteTimeGetCurrent()
    private var sampleBytes: Int64 = 0
    private var smoothedSpeed: Double = 0

    /// Starts a download. The completion closure runs on a background queue.
    func download(from url: URL,
                  to destination: URL,
                  progress: @escaping ProgressHandler,
                  completion: @escaping (Result<URL, Error>) -> Void) {
        lock.lock()
        if finished {
            // cancel() arrived before the download started.
            lock.unlock()
            completion(.failure(DownloadError.cancelled))
            return
        }
        destinationURL = destination
        progressHandler = progress
        completionHandler = completion
        sampleTime = CFAbsoluteTimeGetCurrent()
        sampleBytes = 0
        smoothedSpeed = 0
        lock.unlock()

        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 60 * 60 * 12
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData

        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        lock.lock()
        if finished {
            lock.unlock()
            session.invalidateAndCancel()
            return
        }
        self.session = session
        lock.unlock()

        var request = URLRequest(url: url)
        request.setValue("ePhone/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 60

        let task = session.downloadTask(with: request)
        task.resume()
    }

    /// Cancels the download and reports a cancellation error once. Safe to
    /// call from any thread, also before or during download().
    func cancel() {
        lock.lock()
        let session = self.session
        lock.unlock()
        session?.invalidateAndCancel()
        finish(.failure(DownloadError.cancelled))
    }

    private func finish(_ result: Result<URL, Error>) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let completion = completionHandler
        completionHandler = nil
        let session = self.session
        self.session = nil
        lock.unlock()

        session?.finishTasksAndInvalidate()
        completion?(result)
    }

    // MARK: - URLSessionDownloadDelegate

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        let elapsed = now - sampleTime
        if elapsed >= 0.25 {
            let delta = totalBytesWritten - sampleBytes
            let instant = Double(delta) / elapsed
            smoothedSpeed = smoothedSpeed == 0 ? instant : (smoothedSpeed * 0.65) + (instant * 0.35)
            sampleTime = now
            sampleBytes = totalBytesWritten
        }
        let speed = smoothedSpeed
        let handler = progressHandler
        lock.unlock()
        handler?(totalBytesWritten, totalBytesExpectedToWrite, speed)
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        let response = downloadTask.response as? HTTPURLResponse
        if let response = response, !(200...299).contains(response.statusCode) {
            finish(.failure(DownloadError.httpStatus(response.statusCode)))
            return
        }

        if let mimeType = response?.mimeType?.lowercased(),
           mimeType.contains("text/html") || mimeType.contains("application/xhtml") {
            let host = downloadTask.originalRequest?.url?.host ?? "vendor"
            finish(.failure(DownloadError.sourcePage(host)))
            return
        }

        lock.lock()
        let destination = destinationURL
        lock.unlock()
        guard let destination = destination else {
            finish(.failure(DownloadError.cannotStore("the destination is missing")))
            return
        }

        do {
            let values = try location.resourceValues(forKeys: [.fileSizeKey])
            if let size = values.fileSize, size == 0 {
                finish(.failure(DownloadError.emptyFile))
                return
            }

            try AppPaths.ensureDirectory(destination.deletingLastPathComponent())
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success(destination))
        } catch {
            finish(.failure(DownloadError.cannotStore(error.localizedDescription)))
        }
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        if let error = error {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                finish(.failure(DownloadError.cancelled))
            } else {
                finish(.failure(error))
            }
        } else {
            lock.lock()
            let done = finished
            let destination = destinationURL
            lock.unlock()
            guard !done else { return }
            if let destination = destination,
               FileManager.default.fileExists(atPath: destination.path) {
                finish(.success(destination))
            } else {
                finish(.failure(DownloadError.emptyFile))
            }
        }
    }
}
