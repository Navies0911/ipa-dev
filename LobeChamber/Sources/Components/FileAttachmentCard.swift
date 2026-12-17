import Foundation
import SwiftUI

/// Flat borderless file attachment / exported artifact card with S3 presigned expiry badge support.
struct FileAttachmentCard: View {
    @Environment(\.appTheme) private var theme

    let file: MessageFileItem
    let isLoading: Bool
    let onTap: () -> Void

    init(file: MessageFileItem, isLoading: Bool = false, onTap: @escaping () -> Void) {
        self.file = file
        self.isLoading = isLoading
        self.onTap = onTap
    }

    var body: some View {
        let meta = FileBadgeMeta.from(filename: file.name, fileType: file.fileType, theme: theme)
        let expiry = PresignedExpiry.parse(from: file.url)

        Button {
            guard !isLoading else { return }
            OCHaptics.selection()
            onTap()
        } label: {
            HStack(spacing: OCSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(meta.tint.opacity(theme.isDark ? 0.16 : 0.12))
                        .frame(width: 40, height: 40)

                    Image(systemName: meta.systemImage)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(meta.tint)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name.isEmpty ? "Attachment" : file.name)
                        .font(OCTypography.uiCaption)
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    metadataLine(meta: meta, expiry: expiry)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                trailingIndicator(expiry: expiry)
            }
            .padding(.horizontal, OCSpacing.md)
            .padding(.vertical, OCSpacing.sm + 1)
            .frame(minHeight: 58)
            .ocTile(cornerRadius: 14)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
        .accessibilityLabel(file.name.isEmpty ? "Attachment" : file.name)
        .accessibilityHint(isLoading ? "Downloading" : "Opens preview")
    }

    @ViewBuilder
    private func metadataLine(meta: FileBadgeMeta, expiry: PresignedExpiry?) -> some View {
        HStack(spacing: 5) {
            Text(meta.label)
                .font(OCTypography.uiMicro)
                .foregroundStyle(theme.textMuted)
                .lineLimit(1)

            if let size = file.size, size > 0 {
                Text("·")
                    .font(OCTypography.uiMicro)
                    .foregroundStyle(theme.textSeparator)
                Text(Formatters.byteCount(size))
                    .font(OCTypography.uiMicro)
                    .monospacedDigit()
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
            }

            if let expiry {
                switch expiry {
                case .expired:
                    Text("·")
                        .font(OCTypography.uiMicro)
                        .foregroundStyle(theme.textSeparator)
                    Text("Link expired")
                        .font(OCTypography.uiMicroMedium)
                        .foregroundStyle(theme.statusAttention)
                        .lineLimit(1)
                case .expiringSoon(let hours):
                    Text("·")
                        .font(OCTypography.uiMicro)
                        .foregroundStyle(theme.textSeparator)
                    Text(hours <= 1 ? "Expires in <1h" : "Expires in \(hours)h")
                        .font(OCTypography.uiMicroMedium)
                        .monospacedDigit()
                        .foregroundStyle(theme.statusAttention)
                        .lineLimit(1)
                case .valid:
                    EmptyView()
                }
            }
        }
    }

    @ViewBuilder
    private func trailingIndicator(expiry: PresignedExpiry?) -> some View {
        if isLoading {
            ProgressView()
                .controlSize(.small)
                .tint(theme.textMuted)
                .frame(width: 24, height: 24)
        } else if case .expired = expiry, file.id.isEmpty {
            Text("Expired")
                .font(OCTypography.uiMicroMedium)
                .foregroundStyle(theme.statusAttention)
                .padding(.horizontal, OCSpacing.sm)
                .padding(.vertical, 4)
                .background(theme.statusAttentionBg, in: Capsule())
        } else {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(theme.textMuted)
                .frame(width: 24, height: 24)
        }
    }
}

// MARK: - Helpers

private struct FileBadgeMeta {
    let label: String
    let systemImage: String
    let tint: Color

    static func from(filename: String, fileType: String?, theme: AppTheme) -> FileBadgeMeta {
        let ext = (filename as NSString).pathExtension.lowercased()
        let mime = (fileType ?? "").lowercased()

        switch ext {
        case "pdf":
            return FileBadgeMeta(label: "PDF", systemImage: "doc.richtext", tint: theme.statusError)
        case "ppt", "pptx", "key":
            return FileBadgeMeta(label: "Slides", systemImage: "rectangle.on.rectangle.angled", tint: theme.statusAttention)
        case "doc", "docx", "pages", "rtf":
            return FileBadgeMeta(label: "Document", systemImage: "doc.text", tint: theme.statusRunning)
        case "xls", "xlsx", "numbers", "csv":
            return FileBadgeMeta(label: ext == "csv" ? "CSV" : "Spreadsheet", systemImage: "tablecells", tint: theme.statusCompleted)
        case "zip", "tar", "gz", "tgz", "7z", "rar":
            return FileBadgeMeta(label: "Archive", systemImage: "archivebox", tint: theme.textSecondary)
        case "html", "htm":
            return FileBadgeMeta(label: "HTML", systemImage: "doc.plaintext", tint: theme.link)
        case "png", "jpg", "jpeg", "webp", "gif", "heic", "svg":
            return FileBadgeMeta(label: ext.uppercased(), systemImage: "photo", tint: theme.link)
        case "mp3", "wav", "m4a", "aac", "ogg", "flac":
            return FileBadgeMeta(label: "Audio", systemImage: "waveform", tint: theme.textSecondary)
        case "mp4", "mov", "webm", "mkv":
            return FileBadgeMeta(label: "Video", systemImage: "film", tint: theme.textSecondary)
        case "json", "yaml", "yml", "xml", "toml", "md", "txt", "swift", "ts", "tsx", "js", "py", "go", "rs", "sql", "sh":
            return FileBadgeMeta(label: ext.uppercased(), systemImage: "chevron.left.forwardslash.chevron.right", tint: theme.inlineCodeText)
        default:
            if mime.hasPrefix("image/") {
                return FileBadgeMeta(label: "Image", systemImage: "photo", tint: theme.link)
            }
            if mime == "application/pdf" {
                return FileBadgeMeta(label: "PDF", systemImage: "doc.richtext", tint: theme.statusError)
            }
            let label = ext.isEmpty ? "File" : ext.uppercased()
            return FileBadgeMeta(label: label, systemImage: "doc", tint: theme.textMuted)
        }
    }
}

private enum PresignedExpiry {
    case valid
    case expiringSoon(hours: Int)
    case expired

    static func parse(from rawURL: String?) -> PresignedExpiry? {
        guard let rawURL,
              let components = URLComponents(string: rawURL),
              let items = components.queryItems else {
            return nil
        }

        let amzDate = items.first { $0.name.caseInsensitiveCompare("X-Amz-Date") == .orderedSame }?.value
        let amzExpires = items.first { $0.name.caseInsensitiveCompare("X-Amz-Expires") == .orderedSame }?.value

        guard let amzDate, let amzExpires, let seconds = Double(amzExpires), seconds > 0 else {
            return nil
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"

        guard let issuedAt = formatter.date(from: amzDate.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return nil
        }

        let expiresAt = issuedAt.addingTimeInterval(seconds)
        let remaining = expiresAt.timeIntervalSinceNow
        if remaining <= 0 {
            return .expired
        }
        let hours = Int(ceil(remaining / 3600.0))
        if hours <= 24 {
            return .expiringSoon(hours: max(1, hours))
        }
        return .valid
    }
}
