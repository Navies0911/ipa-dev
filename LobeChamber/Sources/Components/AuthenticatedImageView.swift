import Foundation
import Security
import SwiftUI
import UIKit

/// Cached authenticated image view with pinch-to-zoom lightbox and share sheet support.
struct AuthenticatedImageView: View {
    @Environment(\.appTheme) private var theme

    let urlString: String
    let loader: (@Sendable (String) async throws -> Data)?
    var maxHeight: CGFloat = 280
    var fileId: String? = nil
    var serverBaseURL: String? = nil
    var title: String? = nil
    var onTapImage: ((URL, String?) -> Void)? = nil

    @State private var image: UIImage?
    @State private var isLoading = false
    @State private var didFail = false
    @State private var retryID = UUID()
    @State private var showFallbackLightbox = false

    init(
        urlString: String,
        loader: (@Sendable (String) async throws -> Data)? = nil,
        maxHeight: CGFloat = 280,
        fileId: String? = nil,
        serverBaseURL: String? = nil,
        title: String? = nil,
        onTapImage: ((URL, String?) -> Void)? = nil
    ) {
        self.urlString = urlString
        self.loader = loader
        self.maxHeight = maxHeight
        self.fileId = fileId
        self.serverBaseURL = serverBaseURL
        self.title = title
        self.onTapImage = onTapImage
    }

    private var resolvedURLString: String {
        AuthenticatedImageFetcher.resolveURLString(urlString, serverBaseURL: serverBaseURL)
    }

    private var syncCachedImage: UIImage? {
        let primary = resolvedURLString
        if !primary.isEmpty, let cached = AuthenticatedImageCache.shared.image(forKey: primary) {
            return cached
        }
        if let fileId, !fileId.isEmpty,
           let cached = AuthenticatedImageCache.shared.image(forKey: "file:\(fileId)") {
            return cached
        }
        return nil
    }

    @ViewBuilder
    var body: some View {
        let activeImage = image ?? syncCachedImage
        if onTapImage != nil {
            contentView
        } else {
            contentView
                .fullScreenCover(isPresented: $showFallbackLightbox) {
                    if let activeImage {
                        ImageLightboxSheet(image: activeImage, title: title)
                    }
                }
        }
    }

    private var contentView: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let displayImage = image ?? syncCachedImage

        return Group {
            if let displayImage {
                Button {
                    OCHaptics.selection()
                    if let onTapImage {
                        let target = URL(string: resolvedURLString) ?? URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines))
                        if let target {
                            onTapImage(target, title)
                        }
                    } else {
                        showFallbackLightbox = true
                    }
                } label: {
                    Image(uiImage: displayImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: maxHeight)
                        .clipShape(shape)
                        .overlay {
                            shape.strokeBorder(theme.divider.opacity(0.6), lineWidth: OCMetrics.hairline)
                        }
                }
                .buttonStyle(OCTactileButtonStyle(pressedScale: 0.985, pressedOpacity: 0.94))
                .accessibilityLabel(title?.isEmpty == false ? title! : "图片附件")
                .accessibilityHint("轻点全屏查看")
            } else if didFail {
                failureTile(shape: shape)
            } else {
                loadingPlaceholder(shape: shape)
            }
        }
        .task(id: "\(resolvedURLString)|\(fileId ?? "")|\(retryID.uuidString)") {
            await loadImage()
        }
    }

    private func loadingPlaceholder(shape: RoundedRectangle) -> some View {
        let side = min(maxHeight, 180)
        return shape
            .fill(theme.bgTile)
            .frame(minWidth: side, idealWidth: side, maxWidth: .infinity)
            .frame(height: side)
            .overlay {
                Image(systemName: "photo")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(theme.textSeparator)
            }
            .ocPulse(isLoading || image == nil)
    }

    private func failureTile(shape: RoundedRectangle) -> some View {
        HStack(spacing: OCSpacing.sm) {
            Image(systemName: "photo.badge.exclamationmark")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(theme.textMuted)

            Text("无法加载图片")
                .font(OCTypography.uiCaptionRegular)
                .foregroundStyle(theme.textMuted)

            Spacer(minLength: OCSpacing.sm)

            Button("重试") {
                OCHaptics.selection()
                retryID = UUID()
            }
            .font(OCTypography.uiCaption)
            .foregroundStyle(theme.accentPrimary)
            .frame(minHeight: 32)
        }
        .padding(.horizontal, OCSpacing.md)
        .padding(.vertical, OCSpacing.md)
        .background(theme.bgTile, in: shape)
    }

    private func loadImage() async {
        let primary = resolvedURLString
        guard !primary.isEmpty else {
            didFail = true
            isLoading = false
            return
        }

        if let cached = AuthenticatedImageCache.shared.image(forKey: primary) {
            image = cached
            didFail = false
            isLoading = false
            return
        }
        if let fileId, !fileId.isEmpty,
           let cached = AuthenticatedImageCache.shared.image(forKey: "file:\(fileId)") {
            image = cached
            didFail = false
            isLoading = false
            return
        }

        isLoading = true
        didFail = false

        let decoded = await AuthenticatedImageFetcher.fetchImage(
            urlString: primary,
            fileId: fileId,
            serverBaseURL: serverBaseURL,
            loader: loader
        )
        guard !Task.isCancelled else { return }

        if let decoded {
            image = decoded
            didFail = false
        } else {
            didFail = true
        }
        isLoading = false
    }
}

// MARK: - Fetcher & In-Memory Image Cache

enum AuthenticatedImageFetcher {
    private static let directSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.httpMaximumConnectionsPerHost = 2
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        return URLSession(configuration: config)
    }()

    static func resolveURLString(_ raw: String, serverBaseURL: String?) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return trimmed
        }
        if trimmed.hasPrefix("/"), let base = serverBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines), !base.isEmpty {
            let cleanBase = base.hasSuffix("/") ? String(base.dropLast()) : base
            return cleanBase + trimmed
        }
        return trimmed
    }

    static func fetchImage(
        urlString: String,
        fileId: String? = nil,
        serverBaseURL: String? = nil,
        loader: (@Sendable (String) async throws -> Data)? = nil
    ) async -> UIImage? {
        let primary = resolveURLString(urlString, serverBaseURL: serverBaseURL)
        guard !primary.isEmpty else { return nil }

        if let cached = AuthenticatedImageCache.shared.image(forKey: primary) {
            return cached
        }
        if let fileId, !fileId.isEmpty,
           let cached = AuthenticatedImageCache.shared.image(forKey: "file:\(fileId)") {
            return cached
        }

        let fetchData: @Sendable (String) async throws -> Data = loader ?? { target in
            try await directDownload(urlString: target)
        }

        do {
            let data = try await fetchData(primary)
            guard !Task.isCancelled else { return nil }
            if let decoded = await decodeImage(data) {
                AuthenticatedImageCache.shared.store(decoded, forKey: primary)
                if let fileId, !fileId.isEmpty {
                    AuthenticatedImageCache.shared.store(decoded, forKey: "file:\(fileId)")
                }
                return decoded
            }
        } catch {
            guard !Task.isCancelled else { return nil }
            if isLikelyExpiredPresignedError(error),
               let fileId, !fileId.isEmpty,
               !fileId.contains("/"),
               !fileId.hasPrefix("http"),
               !primary.contains("/f/\(fileId)") {
                let fallback = resolveURLString("/f/\(fileId)", serverBaseURL: serverBaseURL)
                if let data = try? await fetchData(fallback), !Task.isCancelled,
                   let decoded = await decodeImage(data) {
                    AuthenticatedImageCache.shared.store(decoded, forKey: primary)
                    AuthenticatedImageCache.shared.store(decoded, forKey: "file:\(fileId)")
                    return decoded
                }
            }
        }
        return nil
    }

    private static func directDownload(urlString: String) async throws -> Data {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw APIError.invalidServerURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.assumesHTTP3Capable = false
        let (data, response) = try await TRPCClient.performData(
            request,
            using: directSession,
            isIdempotent: true,
            category: "images",
            label: "direct-download"
        )
        guard let http = response as? HTTPURLResponse else {
            throw APIError.networkError("Invalid HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.httpError(statusCode: http.statusCode, message: "Download failed")
        }
        return data
    }

    private static func decodeImage(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            UIImage(data: data)
        }.value
    }

    private static func isLikelyExpiredPresignedError(_ error: Error) -> Bool {
        if let apiError = error as? APIError,
           case .httpError(let status, _) = apiError {
            return status == 400 || status == 403 || status == 404
        }
        let desc = error.localizedDescription
        return desc.contains("403") || desc.contains("400")
    }
}

final class AuthenticatedImageCache: @unchecked Sendable {
    static let shared = AuthenticatedImageCache()
    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 60
        c.totalCostLimit = 48 * 1024 * 1024
        return c
    }()

    func image(forKey key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ image: UIImage, forKey key: String) {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }
}

// MARK: - Pinch-to-Zoom Lightbox

struct ImageLightboxSheet: View {
    @Environment(\.dismiss) private var dismiss

    let image: UIImage
    var title: String? = nil

    init(image: UIImage, title: String? = nil) {
        self.image = image
        self.title = title
    }

    @State private var scale: CGFloat = 1.0
    @GestureState private var pinchScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @GestureState private var dragOffset: CGSize = .zero

    private var activeScale: CGFloat {
        min(5.0, max(1.0, scale * pinchScale))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(activeScale)
                    .offset(
                        x: activeScale > 1.01 ? offset.width + dragOffset.width : 0,
                        y: activeScale > 1.01 ? offset.height + dragOffset.height : 0
                    )
                    .gesture(
                        MagnifyGesture()
                            .updating($pinchScale) { value, state, _ in
                                state = value.magnification
                            }
                            .onEnded { value in
                                scale = min(5.0, max(1.0, scale * value.magnification))
                                if scale <= 1.01 {
                                    scale = 1.0
                                    offset = .zero
                                }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture()
                            .updating($dragOffset) { value, state, _ in
                                if scale > 1.01 {
                                    state = value.translation
                                }
                            }
                            .onEnded { value in
                                if scale > 1.01 {
                                    offset.width += value.translation.width
                                    offset.height += value.translation.height
                                } else if value.translation.height > 120 {
                                    dismiss()
                                }
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(OCMotion.popup) {
                            if scale > 1.5 {
                                scale = 1.0
                                offset = .zero
                            } else {
                                scale = 2.5
                            }
                        }
                    }
            }
            .toolbarBackground(.black.opacity(0.65), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                if let title, !title.isEmpty {
                    ToolbarItem(placement: .principal) {
                        Text(title)
                            .font(OCTypography.uiCaption)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(.white)
                }
                ToolbarItem(placement: .primaryAction) {
                    let swiftImage = Image(uiImage: image)
                    ShareLink(
                        item: swiftImage,
                        preview: SharePreview(title?.isEmpty == false ? title! : "图片", image: swiftImage)
                    ) {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("分享图片")
                }
            }
        }
    }
}

/// Full-screen lightbox wrapper that loads a remote/cached image URL for a hoisted root `.fullScreenCover`.
struct RemoteImageLightboxSheet: View {
    @Environment(\.dismiss) private var dismiss

    let url: URL
    var fileId: String? = nil
    var title: String? = nil
    var serverBaseURL: String? = nil
    var loader: (@Sendable (String) async throws -> Data)? = nil

    @State private var image: UIImage?
    @State private var didFail = false
    @State private var retryID = UUID()

    init(
        url: URL,
        fileId: String? = nil,
        title: String? = nil,
        serverBaseURL: String? = nil,
        loader: (@Sendable (String) async throws -> Data)? = nil
    ) {
        self.url = url
        self.fileId = fileId
        self.title = title
        self.serverBaseURL = serverBaseURL
        self.loader = loader
    }

    var body: some View {
        Group {
            if let image {
                ImageLightboxSheet(image: image, title: title)
            } else {
                NavigationStack {
                    ZStack {
                        Color.black.ignoresSafeArea()
                        if didFail {
                            VStack(spacing: OCSpacing.md) {
                                Image(systemName: "photo.badge.exclamationmark")
                                    .font(.system(size: 32))
                                    .foregroundStyle(.white.opacity(0.65))
                                Text("无法加载图片")
                                    .font(OCTypography.uiCaption)
                                    .foregroundStyle(.white.opacity(0.8))
                                Button("重试") {
                                    retryID = UUID()
                                }
                                .font(OCTypography.uiCaption)
                                .foregroundStyle(.white)
                                .padding(.horizontal, OCSpacing.lg)
                                .padding(.vertical, OCSpacing.sm)
                                .background(Color.white.opacity(0.16), in: Capsule())
                            }
                        } else {
                            ProgressView()
                                .tint(.white)
                        }
                    }
                    .toolbarBackground(.black.opacity(0.65), for: .navigationBar)
                    .toolbarBackground(.visible, for: .navigationBar)
                    .toolbarColorScheme(.dark, for: .navigationBar)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("完成") { dismiss() }
                                .foregroundStyle(.white)
                        }
                    }
                }
            }
        }
        .task(id: "\(url.absoluteString)|\(retryID.uuidString)") {
            didFail = false
            let fetched = await AuthenticatedImageFetcher.fetchImage(
                urlString: url.absoluteString,
                fileId: fileId,
                serverBaseURL: serverBaseURL,
                loader: loader
            )
            if !Task.isCancelled {
                image = fetched
                didFail = (fetched == nil)
            }
        }
    }
}
