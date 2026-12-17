import QuickLook
import SwiftUI
import UIKit

/// Native `QLPreviewController` sheet with share action for downloaded files.
struct QuickLookSheet: View {
    @Environment(\.dismiss) private var dismiss

    let url: URL

    init(url: URL) {
        self.url = url
    }

    private var fileTitle: String {
        let name = url.lastPathComponent
        return name.isEmpty ? "Preview" : name
    }

    var body: some View {
        NavigationStack {
            QuickLookRepresentable(url: url)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(fileTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Share file")
                    }
                }
        }
    }
}

private struct QuickLookRepresentable: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url)
    }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        if context.coordinator.url != url {
            context.coordinator.url = url
            controller.reloadData()
        }
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL
        init(url: URL) { self.url = url }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}
