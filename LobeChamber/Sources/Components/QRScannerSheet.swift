import AVFoundation
import SwiftUI
import UIKit
import Vision
import VisionKit

/// QR code scanner powered by VisionKit `DataScannerViewController`,
/// with graceful manual-entry fallback on Simulator, unsupported hardware, or denied camera access.
struct QRScannerSheet: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.openURL) private var openURL

    let onScanned: (String) -> Void
    let onCancel: () -> Void

    @State private var cameraAuthorized: Bool?
    @State private var showManualEntry = false
    @State private var manualText = ""
    @State private var didEmit = false

    init(onScanned: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.onScanned = onScanned
        self.onCancel = onCancel
    }

    private var scannerSupported: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    var body: some View {
        NavigationStack {
            Group {
                if showManualEntry || !scannerSupported || cameraAuthorized == false {
                    fallbackView
                } else {
                    scannerView
                }
            }
            .navigationTitle("Scan QR Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onCancel() }
                }
                if scannerSupported && cameraAuthorized != false {
                    ToolbarItem(placement: .primaryAction) {
                        Button(showManualEntry ? "Camera" : "Paste") {
                            OCHaptics.selection()
                            showManualEntry.toggle()
                        }
                    }
                }
            }
        }
        .task {
            await checkCameraPermission()
        }
    }

    private var scannerView: some View {
        ZStack {
            QRDataScannerRepresentable { payload in
                emit(payload)
            }
            .ignoresSafeArea(edges: .bottom)

            VStack {
                Spacer()
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.85), lineWidth: 2)
                    .frame(width: 230, height: 230)
                    .shadow(color: .black.opacity(0.35), radius: 8)
                Spacer()
                Text("Point your camera at the pairing QR code")
                    .font(OCTypography.uiCaption)
                    .foregroundStyle(.white)
                    .padding(.horizontal, OCSpacing.lg)
                    .padding(.vertical, OCSpacing.sm)
                    .background(Color.black.opacity(0.6), in: Capsule())
                    .padding(.bottom, OCSpacing.xxxl)
            }
            .allowsHitTesting(false)
        }
    }

    private var fallbackView: some View {
        ScrollView {
            VStack(spacing: OCSpacing.xl) {
                VStack(spacing: OCSpacing.sm) {
                    Image(systemName: cameraAuthorized == false ? "camera.fill" : "qrcode.viewfinder")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(theme.textMuted)

                    Text(fallbackTitle)
                        .font(OCTypography.headerTitle)
                        .foregroundStyle(theme.textPrimary)

                    Text(fallbackMessage)
                        .font(OCTypography.uiCaptionRegular)
                        .foregroundStyle(theme.textMuted)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, OCSpacing.xxxl)

                if cameraAuthorized == false {
                    Button {
                        if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                            openURL(settingsURL)
                        }
                    } label: {
                        Text("Open Settings")
                            .font(OCTypography.uiCaption)
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, OCSpacing.lg)
                            .frame(minHeight: 40)
                            .ocSurfaceButton(cornerRadius: OCRadius.tile)
                    }
                    .buttonStyle(.plain)
                }

                VStack(alignment: .leading, spacing: OCSpacing.sm) {
                    Text("Or paste pairing code")
                        .font(OCTypography.uiCaption)
                        .foregroundStyle(theme.textMuted)

                    TextField("Pairing URL or token", text: $manualText, axis: .vertical)
                        .lineLimit(2...5)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(OCTypography.code(size: 13))
                        .padding(OCSpacing.md)
                        .ocTile(cornerRadius: OCRadius.tile)

                    HStack(spacing: OCSpacing.sm) {
                        Button {
                            if let clip = UIPasteboard.general.string {
                                manualText = clip
                            }
                        } label: {
                            Label("Paste", systemImage: "doc.on.clipboard")
                                .font(OCTypography.uiCaption)
                                .foregroundStyle(theme.textPrimary)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 44)
                                .ocSurfaceButton(cornerRadius: OCRadius.tile)
                        }
                        .buttonStyle(.plain)

                        let trimmed = manualText.trimmingCharacters(in: .whitespacesAndNewlines)
                        Button {
                            emit(trimmed)
                        } label: {
                            Text("Continue")
                                .font(OCTypography.uiCaption)
                                .foregroundStyle(theme.accentPrimaryFg)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 44)
                                .background(
                                    theme.accentPrimary.opacity(trimmed.isEmpty ? 0.45 : 1.0),
                                    in: RoundedRectangle(cornerRadius: OCRadius.tile, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(trimmed.isEmpty)
                    }
                }
            }
            .padding(.horizontal, OCSpacing.xl)
        }
        .background(theme.bgCanvas)
    }

    private var fallbackTitle: String {
        if cameraAuthorized == false { return "Camera Access Needed" }
        if showManualEntry { return "Enter Pairing Code" }
        return "Camera Scanner Unavailable"
    }

    private var fallbackMessage: String {
        if cameraAuthorized == false {
            return "Allow camera access in Settings to scan QR codes, or paste the pairing payload below."
        }
        if showManualEntry {
            return "Paste the pairing URL or token copied from your desktop CLI or app."
        }
        return "This device does not support live QR scanning. Paste the pairing payload below instead."
    }

    private func emit(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !didEmit, !trimmed.isEmpty else { return }
        didEmit = true
        OCHaptics.notification(.success)
        onScanned(trimmed)
    }

    private func checkCameraPermission() async {
        guard scannerSupported else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraAuthorized = true
        case .notDetermined:
            cameraAuthorized = await AVCaptureDevice.requestAccess(for: .video)
        case .denied, .restricted:
            cameraAuthorized = false
        @unknown default:
            cameraAuthorized = false
        }
    }
}

// MARK: - VisionKit Wrapper

private struct QRDataScannerRepresentable: UIViewControllerRepresentable {
    let onScanned: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onScanned: onScanned)
    }

    func makeUIViewController(context: Context) -> ScannerHostController {
        let host = ScannerHostController()
        host.delegate = context.coordinator
        return host
    }

    func updateUIViewController(_ uiViewController: ScannerHostController, context: Context) {
        context.coordinator.onScanned = onScanned
    }

    static func dismantleUIViewController(_ uiViewController: ScannerHostController, coordinator: Coordinator) {
        uiViewController.stopScanningIfNeeded()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onScanned: (String) -> Void
        private var didEmit = false

        init(onScanned: @escaping (String) -> Void) {
            self.onScanned = onScanned
        }

        func dataScanner(
            _ dataScanner: DataScannerViewController,
            didAdd addedItems: [RecognizedItem],
            allItems: [RecognizedItem]
        ) {
            handle(items: addedItems, scanner: dataScanner)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            handle(items: [item], scanner: dataScanner)
        }

        private func handle(items: [RecognizedItem], scanner: DataScannerViewController) {
            guard !didEmit else { return }
            for item in items {
                if case .barcode(let barcode) = item,
                   let payload = barcode.payloadStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !payload.isEmpty {
                    didEmit = true
                    scanner.stopScanning()
                    DispatchQueue.main.async {
                        self.onScanned(payload)
                    }
                    return
                }
            }
        }
    }
}

private final class ScannerHostController: UIViewController {
    weak var delegate: DataScannerViewControllerDelegate?
    private var scanner: DataScannerViewController?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        guard DataScannerViewController.isSupported && DataScannerViewController.isAvailable else { return }
        let controller = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isPinchToZoomEnabled: true,
            isGuidanceEnabled: true,
            isHighlightingEnabled: true
        )
        controller.delegate = delegate
        addChild(controller)
        controller.view.frame = view.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(controller.view)
        controller.didMove(toParent: self)
        self.scanner = controller
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let scanner, !scanner.isScanning {
            try? scanner.startScanning()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopScanningIfNeeded()
    }

    func stopScanningIfNeeded() {
        if let scanner, scanner.isScanning {
            scanner.stopScanning()
        }
    }
}
