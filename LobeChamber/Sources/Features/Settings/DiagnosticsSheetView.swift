import SwiftUI
import UIKit

struct DiagnosticsSheetView: View {
    @ObservedObject var appState: AppState
    @Environment(\.appTheme) private var theme
    @State private var logText: String = ""

    var body: some View {
        ScrollView {
            Text(logText.isEmpty ? "暂无日志记录。" : logText)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(14)
        }
        .background(theme.codeBg.ignoresSafeArea())
        .navigationTitle("诊断日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .ocTopBarTrailing) {
                Button {
                    UIPasteboard.general.string = logText
                    appState.hapticSuccessNonce &+= 1
                    appState.showToast("已复制脱敏日志")
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .disabled(logText.isEmpty)

                ShareLink(item: logText) {
                    Image(systemName: "square.and.arrow.up")
                }
                .disabled(logText.isEmpty)

                Button(role: .destructive) {
                    Task {
                        await DiagnosticsLogger.shared.clear()
                        logText = ""
                    }
                } label: {
                    Image(systemName: "trash")
                }
                .disabled(logText.isEmpty)
            }
        }
        .task {
            logText = await DiagnosticsLogger.shared.exportText()
        }
    }
}
