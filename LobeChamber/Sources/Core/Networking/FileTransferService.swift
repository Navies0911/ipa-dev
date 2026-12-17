import CryptoKit
import Foundation

struct FileTransferService: Sendable {
    let api: LobeAPIClient
    let urlSession: URLSession

    init(api: LobeAPIClient, urlSession: URLSession? = nil) {
        self.api = api
        self.urlSession = urlSession ?? api.trpc.urlSession
    }

    func upload(data: Data, filename: String, mimeType: String) async throws -> (fileId: String, url: String) {
        let isHEIC = ImageTranscoder.isHEICOrHEIF(filename: filename, mimeType: mimeType)
        let prepared = ImageTranscoder.prepareForUpload(
            data: data,
            filename: filename,
            mimeType: mimeType,
            maxDimension: 2048,
            quality: isHEIC ? 0.88 : 0.85
        )
        let finalMime = prepared.mimeType.isEmpty ? "application/octet-stream" : prepared.mimeType
        let hash = Self.sha256Hex(of: prepared.data)
        let pathname = TopicNaming.makeUploadPathname(sha256Hex: hash, filename: prepared.filename)

        let presignedRaw = try await api.trpc.mutateRaw(
            "upload.createS3PreSignedUrl",
            input: .object([
                "pathname": .string(pathname),
                "size": .int(prepared.data.count),
            ])
        )
        guard let presignedString = presignedRaw.stringValue ?? presignedRaw["url"]?.stringValue,
              let presignedURL = URL(string: presignedString) else {
            throw APIError.decodingError("Missing presigned upload URL")
        }

        // Direct PUT to object storage with SigV4 query — NEVER attach LobeHub session cookies.
        var putRequest = URLRequest(url: presignedURL)
        putRequest.httpMethod = "PUT"
        putRequest.httpShouldHandleCookies = false
        putRequest.assumesHTTP3Capable = false
        putRequest.setValue(finalMime, forHTTPHeaderField: "Content-Type")
        putRequest.setValue(String(prepared.data.count), forHTTPHeaderField: "Content-Length")

        let (_, putResponse): (Data, URLResponse)
        do {
            (_, putResponse) = try await urlSession.upload(for: putRequest, from: prepared.data)
        } catch {
            if error is CancellationError || Task.isCancelled {
                throw error
            }
            if let urlError = error as? URLError {
                await DiagnosticsLogger.shared.log(
                    "files",
                    "upload PUT transport error (code \(urlError.code.rawValue)) host=\(presignedURL.host ?? "unknown")"
                )
            }
            throw TRPCClient.mapNetworkError(error)
        }

        if let http = putResponse as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw APIError.httpError(statusCode: http.statusCode, message: "File upload failed")
        }

        let created = try await api.trpc.mutateRaw(
            "file.createFile",
            input: .object([
                "fileType": .string(finalMime),
                "hash": .string(hash),
                "metadata": .object([:]),
                "name": .string(prepared.filename),
                "size": .int(prepared.data.count),
                "url": .string(pathname),
            ])
        )
        let unwrapped = created.unwrappedDataEnvelope()
        guard let fileId = unwrapped["id"]?.stringValue, !fileId.isEmpty else {
            throw APIError.decodingError("Missing file id from file.createFile")
        }
        let remoteUrl = unwrapped["url"]?.stringValue ?? "/f/\(fileId)"
        return (fileId: fileId, url: remoteUrl.isEmpty ? "/f/\(fileId)" : remoteUrl)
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
