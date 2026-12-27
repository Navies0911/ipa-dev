import SwiftUI
import UIKit

struct RootShellView: View {
    @ObservedObject var appState: AppState
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.appTheme) private var theme
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        ZStack(alignment: .top) {
            if sizeClass == .regular {
                regularLayout
            } else {
                compactThreeSurfaceShell
            }

            if let toast = appState.toast {
                toastBanner(toast)
                    .padding(.top, 12)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(50)
            }
        }
        .background(
            KeyboardDismissTapInstaller {
                if appState.isReasoningSliderPresented {
                    withAnimation(OCMotion.popup) {
                        appState.isReasoningSliderPresented = false
                    }
                }
            }
            .allowsHitTesting(false)
        )
        .animation(OCMotion.popup, value: appState.toast)
        .sheet(isPresented: $appState.isSearchPresented) {
            SearchSheetView(appState: appState)
                .presentationDetents([.medium, .large])
                .presentationCornerRadius(24)
                .presentationBackground(theme.bgCanvas)
        }
        .sheet(isPresented: $appState.isSettingsPresented) {
            SettingsSheetView(appState: appState)
                .presentationCornerRadius(24)
                .presentationBackground(theme.bgCanvas)
        }
        .sheet(isPresented: $appState.isToolsHubPresented) {
            ToolsHubSheet(appState: appState)
                .presentationDetents([.medium, .large])
                .presentationCornerRadius(24)
                .presentationBackground(theme.bgCanvas)
        }
        .sheet(isPresented: $appState.isContextSheetPresented) {
            ContextSheetView(appState: appState)
                .presentationDetents([.medium, .large])
                .presentationCornerRadius(24)
                .presentationBackground(theme.bgCanvas)
        }
        .sheet(isPresented: $appState.isContextUsagePresented) {
            ContextUsageSheet(appState: appState)
                .presentationDetents([.medium, .large])
                .presentationCornerRadius(24)
                .presentationBackground(theme.bgCanvas)
        }
        .sheet(isPresented: $appState.isCapabilitySheetPresented) {
            CapabilityLimitsSheet(appState: appState)
                .presentationDetents([.medium, .large])
                .presentationCornerRadius(24)
                .presentationBackground(theme.bgCanvas)
        }
        .sheet(isPresented: $appState.isModelPickerPresented) {
            ModelPickerSheet(appState: appState)
                .presentationDetents([.medium, .large])
                .presentationCornerRadius(24)
                .presentationBackground(theme.bgCanvas)
        }
        .sheet(isPresented: $appState.isDevicesSheetPresented) {
            NavigationStack {
                DevicesSheetView(appState: appState, showDoneButton: true)
            }
            .presentationDetents([.medium, .large])
            .presentationCornerRadius(24)
            .presentationBackground(theme.bgCanvas)
        }
        .sheet(isPresented: $appState.isDiagnosticsSheetPresented) {
            NavigationStack {
                DiagnosticsSheetView(appState: appState)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { appState.isDiagnosticsSheetPresented = false }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
            .presentationCornerRadius(24)
            .presentationBackground(theme.codeBg)
        }
        .sheet(isPresented: $appState.isNewProjectSheetPresented) {
            ProjectEditorSheet(appState: appState, project: nil)
                .presentationDetents([.medium, .large])
                .presentationCornerRadius(24)
                .presentationBackground(theme.bgCanvas)
        }
        .sheet(item: $appState.editingProject) { project in
            ProjectEditorSheet(appState: appState, project: project)
                .presentationDetents([.medium, .large])
                .presentationCornerRadius(24)
                .presentationBackground(theme.bgCanvas)
        }
        .sheet(item: $appState.previewFile) { payload in
            QuickLookSheet(url: payload.url)
        }
        .sheet(item: $appState.expandedWidget) { payload in
            SandboxedWebExpandedSheet(
                kind: payload.kind,
                code: payload.code,
                title: payload.title,
                onSendPrompt: { prompt in
                    appState.handleWidgetPrompt(prompt)
                }
            )
            .environment(\.appTheme, theme)
            .presentationCornerRadius(24)
            .presentationBackground(theme.bgCanvas)
        }
        .fullScreenCover(item: $appState.previewImage) { payload in
            let fileService = appState.files
            RemoteImageLightboxSheet(
                url: payload.url,
                fileId: payload.fileId,
                title: payload.title,
                serverBaseURL: appState.currentServerURL,
                loader: { try await fileService.downloadAuthenticatedData(urlString: $0) }
            )
        }
        .ocOnChange(of: appState.isLeftDrawerOpen || appState.isRightDrawerOpen) { open in
            if open {
                appState.isReasoningSliderPresented = false
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
        }
        .ocSensoryFeedback(.impactLight, trigger: appState.hapticSendNonce) { appState.settings.hapticsEnabled }
        .ocSensoryFeedback(.success, trigger: appState.hapticSuccessNonce) { appState.settings.hapticsEnabled }
        .ocSensoryFeedback(.error, trigger: appState.hapticErrorNonce) { appState.settings.hapticsEnabled }
        .ocSensoryFeedback(.selection, trigger: appState.hapticSelectionNonce) { appState.settings.hapticsEnabled }
        .ocSensoryFeedback(.impactSoft, trigger: appState.hapticCompleteNonce) { appState.settings.hapticsEnabled }
    }

    // MARK: - Regular (iPad / Landscape) 3-Column Adaptive Layout
    private var regularLayout: some View {
        let splitView = NavigationSplitView {
            SessionsDrawerView(appState: appState)
                .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 380)
                .toolbar(.hidden, for: .navigationBar)
        } detail: {
            ChatScreenView(appState: appState, isRegularLayout: true)
                .toolbar(.hidden, for: .navigationBar)
        }
        .navigationSplitViewStyle(.balanced)

        return Group {
            if #available(iOS 17.0, *) {
                splitView
                    .inspector(isPresented: $appState.isRightDrawerOpen) {
                        WorkspaceDrawerView(appState: appState)
                            .inspectorColumnWidth(min: 320, ideal: 380, max: 460)
                    }
            } else {
                HStack(spacing: 0) {
                    splitView
                    if appState.isRightDrawerOpen {
                        Rectangle()
                            .fill(theme.divider)
                            .frame(width: OCMetrics.hairline)
                            .ignoresSafeArea()
                        WorkspaceDrawerView(appState: appState)
                            .frame(width: 360)
                            .background(theme.bgSidebar.ignoresSafeArea())
                            .transition(.move(edge: .trailing))
                    }
                }
                .animation(OCMotion.layout, value: appState.isRightDrawerOpen)
            }
        }
        .background(theme.bgCanvas.ignoresSafeArea())
    }

    // MARK: - Compact (iPhone) 3-Surface Slide-Over Shell
    private var compactThreeSurfaceShell: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let leftWidth = min(width * 0.84, 360)
            let rightWidth = min(width * 0.88, 400)
            let anyOpen = appState.isLeftDrawerOpen || appState.isRightDrawerOpen

            ZStack(alignment: .leading) {
                ChatScreenView(appState: appState, isRegularLayout: false)
                    .frame(width: width, height: geo.size.height)
                    .disabled(anyOpen)

                // Dim scrim
                if anyOpen {
                    Color.black
                        .opacity(theme.isDark ? 0.56 : 0.32)
                        .ignoresSafeArea()
                        .onTapGesture { closeDrawers() }
                        .transition(.opacity)
                        .zIndex(10)
                }

                // Left Sessions Drawer
                SessionsDrawerView(appState: appState)
                    .frame(width: leftWidth, height: geo.size.height)
                    .background(theme.bgSidebar.ignoresSafeArea())
                    .overlay(alignment: .trailing) {
                        Rectangle()
                            .fill(theme.divider)
                            .frame(width: OCMetrics.hairline)
                            .ignoresSafeArea()
                    }
                    .shadow(color: .black.opacity(appState.isLeftDrawerOpen ? 0.28 : 0), radius: 22, x: 4, y: 0)
                    .offset(x: appState.isLeftDrawerOpen ? min(0, dragOffset) : -leftWidth)
                    .zIndex(20)
                    .allowsHitTesting(appState.isLeftDrawerOpen)
                    .accessibilityHidden(!appState.isLeftDrawerOpen)

                // Right Workspace Drawer
                WorkspaceDrawerView(appState: appState)
                    .frame(width: rightWidth, height: geo.size.height)
                    .background(theme.bgSidebar.ignoresSafeArea())
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(theme.divider)
                            .frame(width: OCMetrics.hairline)
                            .ignoresSafeArea()
                    }
                    .shadow(color: .black.opacity(appState.isRightDrawerOpen ? 0.28 : 0), radius: 22, x: -4, y: 0)
                    .offset(x: appState.isRightDrawerOpen ? max(width - rightWidth, width - rightWidth + dragOffset) : width)
                    .zIndex(25)
                    .allowsHitTesting(appState.isRightDrawerOpen)
                    .accessibilityHidden(!appState.isRightDrawerOpen)
            }
            .animation(OCMotion.layout, value: appState.isLeftDrawerOpen)
            .animation(OCMotion.layout, value: appState.isRightDrawerOpen)
            .simultaneousGesture(edgeSwipeGesture(screenWidth: width))
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .background(theme.bgCanvas.ignoresSafeArea())
    }

    private func edgeSwipeGesture(screenWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .local)
            .onChanged { value in
                guard !appState.isSuppressingEdgeSwipe else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                guard abs(dx) > abs(dy) * 1.4 else { return }
                if appState.isLeftDrawerOpen && dx < 0 {
                    dragOffset = dx
                } else if appState.isRightDrawerOpen && dx > 0 {
                    dragOffset = dx
                }
            }
            .onEnded { value in
                guard !appState.isSuppressingEdgeSwipe else {
                    withAnimation(OCMotion.layout) { dragOffset = 0 }
                    return
                }
                let startX = value.startLocation.x
                let dx = value.translation.width
                let dy = value.translation.height
                defer {
                    withAnimation(OCMotion.layout) { dragOffset = 0 }
                }
                guard abs(dx) > abs(dy) * 1.4 else { return }
                let edgeThreshold: CGFloat = 34
                let commitThreshold: CGFloat = 68

                if appState.isLeftDrawerOpen {
                    if dx < -commitThreshold {
                        appState.isLeftDrawerOpen = false
                        appState.hapticSelectionNonce &+= 1
                    }
                } else if appState.isRightDrawerOpen {
                    if dx > commitThreshold {
                        appState.isRightDrawerOpen = false
                        appState.hapticSelectionNonce &+= 1
                    }
                } else {
                    if startX <= edgeThreshold && dx > commitThreshold {
                        appState.isLeftDrawerOpen = true
                        appState.hapticSelectionNonce &+= 1
                    } else if startX >= screenWidth - edgeThreshold && dx < -commitThreshold {
                        appState.isRightDrawerOpen = true
                        appState.hapticSelectionNonce &+= 1
                    }
                }
            }
    }

    private func closeDrawers() {
        withAnimation(OCMotion.layout) {
            appState.isLeftDrawerOpen = false
            appState.isRightDrawerOpen = false
        }
    }

    // MARK: - Toast Banner
    private func toastBanner(_ toast: AppToast) -> some View {
        Button {
            appState.dismissToast()
            if let tid = toast.topicId {
                Task { await appState.selectTopic(topicId: tid) }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: toast.isError ? "exclamationmark.circle.fill" : (toast.topicId != nil ? "checkmark.circle.fill" : "info.circle.fill"))
                    .font(.system(size: 14))
                    .foregroundStyle(toast.isError ? theme.statusError : (toast.topicId != nil ? theme.statusCompleted : theme.accentPrimary))
                Text(toast.message)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if toast.topicId != nil {
                    Spacer(minLength: 4)
                    Text("查看")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.accentPrimary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .ocSurfaceFloating(cornerRadius: 16)
        }
        .buttonStyle(.plain)
    }
}

@MainActor
func dismissGlobalKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

/// Installs a non-cancelling tap recognizer on the host window so tapping anywhere outside
/// editable text fields or native controls dismisses the keyboard without blocking buttons or scrolling.
struct KeyboardDismissTapInstaller: UIViewRepresentable {
    var onTapOutside: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(onTapOutside: onTapOutside) }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        return view
    }

    func updateUIView(_ uiView: AnchorView, context: Context) {
        context.coordinator.onTapOutside = onTapOutside
        context.coordinator.attach(to: uiView.window)
    }

    static func dismantleUIView(_ uiView: AnchorView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class AnchorView: UIView {
        var onWindowChange: ((UIWindow?) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindowChange?(window)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onTapOutside: (() -> Void)?
        private weak var attachedWindow: UIWindow?
        private var recognizer: UITapGestureRecognizer?

        init(onTapOutside: (() -> Void)? = nil) {
            self.onTapOutside = onTapOutside
        }

        func attach(to window: UIWindow?) {
            guard attachedWindow !== window else { return }
            detach()
            guard let window else { return }
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
            tap.cancelsTouchesInView = false
            tap.delaysTouchesBegan = false
            tap.delaysTouchesEnded = false
            tap.delegate = self
            window.addGestureRecognizer(tap)
            attachedWindow = window
            recognizer = tap
        }

        func detach() {
            if let tap = recognizer, let window = attachedWindow {
                window.removeGestureRecognizer(tap)
            }
            recognizer = nil
            attachedWindow = nil
        }

        @objc private func handleTap() {
            attachedWindow?.endEditing(true)
            onTapOutside?()
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let touchedView = touch.view else { return true }
            let hostWindow = attachedWindow ?? touchedView.window
            if let attachedWindow, touchedView.window !== attachedWindow {
                return false
            }
            let location = touch.location(in: hostWindow)
            if KeyboardDismissExclusionRegistry.shared.contains(location, in: hostWindow) {
                return false
            }
            var current: UIView? = touchedView
            while let view = current {
                if view is UITextField || view is UIControl {
                    return false
                }
                if let textView = view as? UITextView, textView.isEditable {
                    return false
                }
                current = view.superview
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}
