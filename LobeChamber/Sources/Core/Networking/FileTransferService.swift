import CryptoKit
import Foundation
import Security

private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var lastFraction: Double = -1
    private var lastReportedAt: Date = .distantPast
    private let onProgress: @Sendable (Double) -> Void

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        guard totalBytesExpectedToSend > 0 else { return }
        let fraction = min(1.0, max(0.0, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
        let now = Date()
        var shouldReport = false
        lock.lock()
        if fraction >= 1.0 || (fraction - lastFraction) >= 0.02 || now.timeIntervalSince(lastReportedAt) >= 0.1 {
            lastFraction = fraction
            lastReportedAt = now
            shouldReport = true
        }
        lock.unlock()
        if shouldReport {
            onProgress(fraction)
        }
    }
}

struct FileTransferService: Sendable {
    static let recommendedMaxFileBytes: Int64 = 100 * 1024 * 1024
    static let hardMaxFileBytes: Int64 = 200 * 1024 * 1024
    static let inlineImageTranscodeLimitBytes: Int64 = 40 * 1024 * 1024

    private static let defaultUploadSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 2
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 90
        config.timeoutIntervalForResource = 1800
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        return URLSession(configuration: config)
    }()

    let api: LobeAPIClient
    let urlSession: URLSession
    let uploadSession: URLSession

    init(api: LobeAPIClient, urlSession: URLSession? = nil, uploadSession: URLSession? = nil) {
        self.api = api
        self.urlSession = urlSession ?? api.trpc.urlSession
        self.uploadSession = uploadSession ?? Self.defaultUploadSession
    }

    // MARK: - Staged Upload Disk Helpers

    static func stageFile(from sourceURL: URL, id: UUID, filename: String) throws -> URL {
        let destination = try stagedDestinationURL(id: id, filename: filename)
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.copyItem(at: sourceURL, to: destination)
        return destination
    }

    static func stageData(_ data: Data, id: UUID, filename: String) throws -> URL {
        let destination = try stagedDestinationURL(id: id, filename: filename)
        try data.write(to: destination, options: .atomic)
        return destination
    }

    static func removeStagedFile(at url: URL?) {
        guard let url else { return }
        let fm = FileManager.default
        try? fm.removeItem(at: url)
        if let root = try? pendingUploadsDirectory() {
            let parent = url.deletingLastPathComponent()
            if parent.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL {
                try? fm.removeItem(at: parent)
            }
        }
    }

    static func cleanupStaleStagedFiles(olderThan seconds: TimeInterval = 86_400) {
        guard let root = try? pendingUploadsDirectory() else { return }
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let cutoff = Date().addingTimeInterval(-seconds)
        for entry in entries {
            let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey])
            let modified = values?.contentModificationDate ?? .distantPast
            if modified < cutoff {
                try? fm.removeItem(at: entry)
            }
        }
    }

    static func clearAllStagedFiles() {
        guard let root = try? pendingUploadsDirectory() else { return }
        try? FileManager.default.removeItem(at: root)
    }

    static func fileSizeBytes(at url: URL) -> Int64? {
        if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
           let size = values.fileSize {
            return Int64(size)
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? NSNumber {
            return size.int64Value
        }
        return nil
    }

    // MARK: - Upload

    func upload(data: Data, filename: String, mimeType: String) async throws -> (fileId: String, url: String) {
        let isHEIC = ImageTranscoder.isHEICOrHEIF(filename: filename, mimeType: mimeType)
        let prepared = ImageTranscoder.prepareForUpload(
            data: data,
            filename: filename,
            mimeType: mimeType,
            maxDimension: 2048,
            quality: isHEIC ? 0.88 : 0.85
        )
        let stagedURL = try Self.stageData(prepared.data, id: UUID(), filename: prepared.filename)
        defer { Self.removeStagedFile(at: stagedURL) }
        return try await uploadFile(
            at: stagedURL,
            filename: prepared.filename,
            mimeType: prepared.mimeType,
            byteSize: Int64(prepared.data.count),
            onProgress: nil
        )
    }

    func uploadFile(
        at fileURL: URL,
        filename: String,
        mimeType: String,
        byteSize: Int64? = nil,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (fileId: String, url: String) {
        let actualSize = byteSize ?? Self.fileSizeBytes(at: fileURL) ?? 0
        if actualSize > Self.hardMaxFileBytes {
            throw APIError.preconditionFailed(
                "单个文件不能超过 200 MB（当前约 \(Self.formatMB(actualSize)) MB）"
            )
        }

        let finalMime = mimeType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "application/octet-stream"
            : mimeType.trimmingCharacters(in: .whitespacesAndNewlines)

        onProgress?(0.04)
        let hash = try Self.sha256Hex(ofFileAt: fileURL)
        try Task.checkCancellation()

        var (pathname, presignedURL) = try await requestPresignedURL(
            hashHex: hash,
            filename: filename,
            byteSize: actualSize
        )
        onProgress?(0.06)

        var handshakeAttempt = 0
        var transientAttempt = 0
        var refreshedPresignedFor403 = false

        while true {
            try Task.checkCancellation()
            // Direct PUT to object storage with SigV4 query — NEVER attach LobeHub session cookies.
            var putRequest = URLRequest(url: presignedURL)
            putRequest.httpMethod = "PUT"
            putRequest.httpShouldHandleCookies = false
            putRequest.assumesHTTP3Capable = false
            putRequest.timeoutInterval = max(90, min(600, Double(actualSize) / (128.0 * 1024.0)))
            putRequest.setValue(finalMime, forHTTPHeaderField: "Content-Type")
            putRequest.setValue(String(actualSize), forHTTPHeaderField: "Content-Length")

            let delegate: UploadProgressDelegate? = onProgress.map { callback in
                UploadProgressDelegate { fraction in
                    callback(0.06 + fraction * 0.88)
                }
            }

            let putResponse: URLResponse
            do {
                (_, putResponse) = try await uploadSession.upload(
                    for: putRequest,
                    fromFile: fileURL,
                    delegate: delegate
                )
            } catch {
                if error is CancellationError || Task.isCancelled {
                    throw CancellationError()
                }
                if let urlError = error as? URLError, urlError.code == .cancelled {
                    throw CancellationError()
                }
                let isHandshake = TRPCClient.isHandshakeError(error)
                // PUT to a presigned object key is idempotent, so retry both handshake and transient transport drops.
                let delays = TRPCClient.retryDelays(for: error, isIdempotent: true)
                let currentAttempt = isHandshake ? handshakeAttempt : transientAttempt
                let canRetry = currentAttempt < delays.count
                let codeStr = (error as? URLError).map { String($0.code.rawValue) } ?? "other"
                await DiagnosticsLogger.shared.log(
                    "files",
                    "upload PUT transport error (code \(codeStr), attempt \(currentAttempt + 1)/\(delays.count + 1), retry=\(canRetry)) host=\(presignedURL.host ?? "unknown")"
                )
                guard canRetry else {
                    throw TRPCClient.mapNetworkError(error)
                }
                let baseDelay = delays[currentAttempt]
                let jitter = Double.random(in: 0...(baseDelay * 0.25))
                if isHandshake {
                    handshakeAttempt += 1
                } else {
                    transientAttempt += 1
                }
                try await Task.sleep(nanoseconds: UInt64((baseDelay + jitter) * 1_000_000_000))
                continue
            }

            guard let http = putResponse as? HTTPURLResponse else {
                throw APIError.networkError("Invalid HTTP response from upload target")
            }

            if (200..<300).contains(http.statusCode) {
                break
            }

            if http.statusCode == 403 && !refreshedPresignedFor403 {
                refreshedPresignedFor403 = true
                await DiagnosticsLogger.shared.log("files", "upload PUT HTTP 403, refreshing presigned URL once")
                (pathname, presignedURL) = try await requestPresignedURL(
                    hashHex: Self.randomHex64(),
                    filename: filename,
                    byteSize: actualSize
                )
                continue
            }

            if (http.statusCode == 408 || http.statusCode == 429 || http.statusCode >= 500)
                && transientAttempt < TRPCClient.transientRetryDelaysSeconds.count {
                let baseDelay = TRPCClient.transientRetryDelaysSeconds[transientAttempt]
                transientAttempt += 1
                await DiagnosticsLogger.shared.log("files", "upload PUT HTTP \(http.statusCode), retrying")
                try await Task.sleep(nanoseconds: UInt64(baseDelay * 1_000_000_000))
                continue
            }

            throw APIError.httpError(statusCode: http.statusCode, message: "文件上传失败（HTTP \(http.statusCode)）")
        }

        onProgress?(0.96)
        let created = try await api.trpc.mutateRaw(
            "file.createFile",
            input: .object([
                "fileType": .string(finalMime),
                "hash": .string(hash),
                "metadata": .object([:]),
                "name": .string(filename),
                "size": .int(Int(actualSize)),
                "url": .string(pathname),
            ])
        )
        let unwrapped = created.unwrappedDataEnvelope()
        guard let fileId = unwrapped["id"]?.stringValue, !fileId.isEmpty else {
            throw APIError.decodingError("Missing file id from file.createFile")
        }
        onProgress?(1.0)
        let remoteUrl = unwrapped["url"]?.stringValue ?? "/f/\(fileId)"
        return (fileId: fileId, url: remoteUrl.isEmpty ? "/f/\(fileId)" : remoteUrl)
    }

    private func requestPresignedURL(
        hashHex: String,
        filename: String,
        byteSize: Int64
    ) async throws -> (pathname: String, url: URL) {
        var candidateHex = hashHex
        for attempt in 0..<3 {
            let pathname = TopicNaming.makeUploadPathname(sha256Hex: candidateHex, filename: filename)
            do {
                let presignedRaw = try await api.trpc.mutateRaw(
                    "upload.createS3PreSignedUrl",
                    input: .object([
                        "pathname": .string(pathname),
                        "size": .int(Int(byteSize)),
                    ])
                )
                guard let presignedString = presignedRaw.stringValue ?? presignedRaw["url"]?.stringValue,
                      let presignedURL = URL(string: presignedString) else {
                    throw APIError.decodingError("Missing presigned upload URL")
                }
                return (pathname, presignedURL)
            } catch {
                if attempt < 2 && Self.isUploadConflictError(error) {
                    candidateHex = Self.randomHex64()
                    continue
                }
                throw error
            }
        }
        throw APIError.networkError("无法生成上传地址，请重试")
    }

    private static func isUploadConflictError(_ error: Error) -> Bool {
        if let apiErr = error as? APIError {
            switch apiErr {
            case .httpError(let status, let msg):
                return status == 409 || msg.lowercased().contains("already in use")
            case .trpcError(let code, let msg):
                let upper = (code ?? "").uppercased()
                let lower = msg.lowercased()
                return upper == "CONFLICT" || lower.contains("already in use") || lower.contains("409")
            default:
                break
            }
        }
        let lower = error.localizedDescription.lowercased()
        return lower.contains("already in use") || lower.contains("conflict") || lower.contains("409")
    }

    func downloadForPreview(fileId: String?, urlString: String?, suggestedName: String) async throws -> URL {
        let fm = FileManager.default
        let cacheDir = try Self.previewCacheDirectory()
        if !fm.fileExists(atPath: cacheDir.path) {
            try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        }

        let ext = TopicNaming.sanitizeUploadExtension(suggestedName)
        let cacheKey = fileId ?? urlString ?? suggestedName
        let keyHash = String(Self.sha256Hex(of: Data(cacheKey.utf8)).prefix(24))
        let baseName = Self.sanitizeBaseFilename(suggestedName)
        let destination = cacheDir.appendingPathComponent("\(baseName)-\(keyHash).\(ext)", isDirectory: false)

        if fm.fileExists(atPath: destination.path),
           let attrs = try? fm.attributesOfItem(atPath: destination.path),
           let size = attrs[.size] as? NSNumber,
           size.int64Value > 0 {
            return destination
        }

        let target: String
        if let urlString, !urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            target = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let fileId, !fileId.isEmpty {
            target = "/f/\(fileId)?download=1"
        } else {
            throw APIError.invalidServerURL
        }

        let data = try await downloadAuthenticatedData(urlString: target)
        try data.write(to: destination, options: .atomic)
        return destination
    }

    func downloadAuthenticatedData(urlString: String) async throws -> Data {
        var request = try await api.trpc.makeAuthenticatedRequest(pathOrURL: urlString, method: "GET")
        request.assumesHTTP3Capable = false
        let (data, response) = try await TRPCClient.performData(
            request,
            using: urlSession,
            isIdempotent: true,
            category: "files",
            label: "download"
        )

        await api.trpc.captureCookies(from: response)

        guard let http = response as? HTTPURLResponse else {
            throw APIError.networkError("Invalid HTTP response")
        }
        if http.statusCode == 401 {
            throw APIError.unauthorized("Unauthorized file access")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.httpError(statusCode: http.statusCode, message: "Download failed")
        }
        return data
    }

    func previewCacheSizeBytes() -> Int64 {
        guard let dir = try? Self.previewCacheDirectory() else { return 0 }
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               values.isRegularFile == true,
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    func clearPreviewCache() throws {
        let dir = try Self.previewCacheDirectory()
        let fm = FileManager.default
        if fm.fileExists(atPath: dir.path) {
            try fm.removeItem(at: dir)
        }
    }

    static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        let chunkSize = 1024 * 1024
        while true {
            var done = false
            autoreleasepool {
                let chunk = handle.readData(ofLength: chunkSize)
                if chunk.isEmpty {
                    done = true
                } else {
                    hasher.update(data: chunk)
                }
            }
            if done { break }
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func randomHex64() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess {
            return bytes.map { String(format: "%02x", $0) }.joined()
        }
        let fallback = UUID().uuidString.replacingOccurrences(of: "-", with: "")
            + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        return fallback.lowercased()
    }

    static func formatMB(_ bytes: Int64) -> String {
        let mb = Double(bytes) / (1024.0 * 1024.0)
        return mb >= 10 ? String(format: "%.0f", mb) : String(format: "%.1f", mb)
    }

    private static func pendingUploadsDirectory() throws -> URL {
        let caches = try FileManager.default.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = caches.appendingPathComponent("PendingUploads", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private static func stagedDestinationURL(id: UUID, filename: String) throws -> URL {
        let root = try pendingUploadsDirectory()
        let folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
        if !FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let ext = TopicNaming.sanitizeUploadExtension(filename)
        let base = sanitizeBaseFilename(filename)
        return folder.appendingPathComponent("\(base).\(ext)", isDirectory: false)
    }

    private static func previewCacheDirectory() throws -> URL {
        let caches = try FileManager.default.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return caches.appendingPathComponent("Previews", isDirectory: true)
    }

    private static func sanitizeBaseFilename(_ filename: String) -> String {
        let ns = (filename as NSString).deletingPathExtension
        let cleaned = ns.replacingOccurrences(
            of: "[^a-zA-Z0-9\\u4e00-\\u9fff_-]",
            with: "_",
            options: .regularExpression
        )
        let trimmed = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "_- "))
        if trimmed.isEmpty { return "file" }
        return String(trimmed.prefix(40))
    }
}
