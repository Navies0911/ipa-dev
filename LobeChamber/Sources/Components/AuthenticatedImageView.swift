import Foundation
import SwiftUI
import UIKit

/// Cached authenticated image view with pinch-to-zoom lightbox and share sheet support.
struct AuthenticatedImageView: View {
    @Environment(\.appTheme) private var theme

    let urlString: String
    let loader: @Sendable (String) async throws -> Data
    var maxHeight: CGFloat = 280

    @State private var image: UIImage?
    @State private var isLoading = false
    @State private var didFail = false
    @State private var retryID = UUID()
    @State private var showLightbox = false

    init(
        urlString: String,
        loader: @escaping @Sendable (String) async throws -> Data,
        maxHeight: CGFloat = 280
    ) {
        self.urlString = urlString
        self.loader = loader
        self.maxHeight = maxHeight
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        Group {
            if let image {
                Button {
                    OCHaptics.selection()
                    showLightbox = true
                } label: {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: maxHeight)
                        .clipShape(shape)
                        .overlay {
                            shape.strokeBorder(theme.divider.opacity(0.6), lineWidth: OCMetrics.hairline)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Image attachment")
                .accessibilityHint("Double tap to inspect full screen")
            } else if didFail {
                failureTile(shape: shape)
            } else {
                loadingPlaceholder(shape: shape)
            }
        }
        .task(id: "\(urlString)|\(retryID.uuidString)") {
            await loadImage()
        }
        .fullScreenCover(isPresented: $showLightbox) {
            if let image {
                ImageLightboxSheet(image: image)
            }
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

            Text("Could not load image")
                .font(OCTypography.uiCaptionRegular)
                .foregroundStyle(theme.textMuted)

            Spacer(minLength: OCSpacing.sm)

            Button("Retry") {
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
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            didFail = true
            isLoading = false
            return
        }

        if let cached = AuthenticatedImageCache.shared.image(forKey: trimmed) {
            image = cached
            didFail = false
            isLoading = false
            return
        }

        isLoading = true
        didFail = false

        do {
            let data = try await loader(trimmed)
            guard !Task.isCancelled else { return }
            let decoded: UIImage? = await Task.detached(priority: .userInitiated) {
                UIImage(data: data)
            }.value
            guard !Task.isCancelled else { return }

            if let decoded {
                AuthenticatedImageCache.shared.store(decoded, forKey: trimmed)
                image = decoded
                didFail = false
            } else {
                didFail = true
            }
        } catch {
            if !Task.isCancelled {
                didFail = true
            }
        }
        isLoading = false
    }
}

// MARK: - In-Memory Image Cache

private final class AuthenticatedImageCache: @unchecked Sendable {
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

private struct ImageLightboxSheet: View {
    @Environment(\.dismiss) private var dismiss

    let image: UIImage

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
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(.white)
                }
                ToolbarItem(placement: .primaryAction) {
                    let swiftImage = Image(uiImage: image)
                    ShareLink(
                        item: swiftImage,
                        preview: SharePreview("Image", image: swiftImage)
                    ) {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Share image")
                }
            }
        }
    }
}
