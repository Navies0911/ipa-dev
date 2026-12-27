import SwiftUI

struct ProjectEditorSheet: View {
    @ObservedObject var appState: AppState
    let project: ProjectItem?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    @State private var name: String = ""
    @State private var descriptionText: String = ""
    @State private var identifier: String = ""
    @State private var isSaving: Bool = false
    @State private var errorMessage: String?

    private var isEditing: Bool { project != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section("项目信息") {
                    TextField("项目名称（必填）", text: $name)
                    TextField("简介（可选）", text: $descriptionText, axis: .vertical)
                        .lineLimit(2...5)
                    if !isEditing {
                        TextField("标识代码（可选，如 PRJ）", text: $identifier)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                    }
                }
                .listRowBackground(theme.bgElevated)
                .listRowSeparatorTint(theme.divider)
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.system(size: 13))
                            .foregroundStyle(theme.statusError)
                    }
                    .listRowBackground(theme.statusErrorBg)
                }
                if let project {
                    Section {
                        Button(role: .destructive) {
                            Task {
                                await appState.deleteProject(id: project.id)
                                dismiss()
                            }
                        } label: {
                            Text("删除项目")
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                    }
                    .listRowBackground(theme.bgElevated)
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.bgCanvas.ignoresSafeArea())
            .navigationTitle(isEditing ? "编辑项目" : "新建项目")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isEditing ? "保存" : "创建") {
                        Task { await save() }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                }
            }
            .onAppear {
                if let project {
                    name = project.name
                    descriptionText = project.description ?? ""
                    identifier = project.identifier ?? ""
                }
            }
        }
    }

    private func save() async {
        errorMessage = nil
        let trimmedIdent = identifier.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !isEditing && !trimmedIdent.isEmpty {
            let valid = trimmedIdent.range(of: "^[A-Z][A-Z0-9]{2,5}$", options: .regularExpression) != nil
            if !valid {
                errorMessage = "标识代码需为大写字母开头、共 3–6 位字母或数字"
                return
            }
        }
        isSaving = true
        defer { isSaving = false }
        do {
            try await appState.createOrUpdateProject(
                existingId: project?.id,
                name: name,
                description: descriptionText,
                identifier: trimmedIdent
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
