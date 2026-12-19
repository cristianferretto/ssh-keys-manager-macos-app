import SwiftUI

struct RenameSSHConfigGroupView: View {
    private let modalHorizontalPadding: CGFloat = 24

    let configPath: String
    let existingCategories: [String]
    let onRename: @MainActor (String, String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedCategory: String
    @State private var newName: String
    @State private var submitController = AsyncActionController()

    init(
        configPath: String,
        existingCategories: [String],
        initialGroupName: String?,
        onRename: @escaping @MainActor (String, String) async throws -> Void
    ) {
        self.configPath = configPath
        self.existingCategories = existingCategories
        self.onRename = onRename

        let resolvedInitial = initialGroupName.flatMap { candidate in
            existingCategories.contains(candidate) ? candidate : nil
        } ?? existingCategories.first ?? ""
        _selectedCategory = State(initialValue: resolvedInitial)
        _newName = State(initialValue: resolvedInitial)
    }

    var body: some View {
        AppSheetScaffold(
            title: "Rename Category",
            subtitle: configPath,
            systemImage: "folder",
            width: 460,
            confirmTitle: "Rename",
            canConfirm: canRename,
            controller: submitController,
            onConfirm: submit
        ) {
            VStack(alignment: .leading, spacing: 12) {
                AppFormCapsule {
                    if existingCategories.count > 1 {
                        GridRow {
                            AppFormFieldLabel(title: "Category")
                            AppFormMenuPicker(
                                selection: $selectedCategory,
                                items: existingCategories.map { category in
                                    AppFormMenuItem(title: category, value: category)
                                },
                                help: "Select category to rename"
                            )
                        }

                        AppFormCapsuleDivider()
                    }

                    GridRow {
                        AppFormFieldLabel(title: "New name")
                        AppFormTextField("Category name", text: $newName, showsLabel: false)
                    }
                }
                .onChange(of: selectedCategory) { _, updatedSelection in
                    newName = updatedSelection
                }

                FormHintText(
                    text: "Updates the #SCE_GROUP label while keeping the group UUID intact so all linked hosts stay assigned."
                )

                if let validationMessage {
                    FormErrorText(message: validationMessage)
                } else if let errorMessage = submitController.errorMessage {
                    FormErrorText(message: errorMessage)
                }
            }
            .padding(.horizontal, modalHorizontalPadding)
            .padding(.vertical, 16)
        }
    }

    private var trimmedNewName: String {
        newName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var validationMessage: String? {
        if !trimmedNewName.isEmpty,
           trimmedNewName != selectedCategory,
           existingCategories.contains(trimmedNewName) {
            return "A category named \"\(trimmedNewName)\" already exists."
        }

        return nil
    }

    private var canRename: Bool {
        !submitController.isPerforming
            && !selectedCategory.isEmpty
            && !trimmedNewName.isEmpty
            && trimmedNewName != selectedCategory
            && validationMessage == nil
    }

    private func submit() {
        guard canRename else {
            return
        }

        let oldName = selectedCategory
        let updatedName = trimmedNewName
        submitController.run(
            operation: {
                try await onRename(oldName, updatedName)
            },
            onSuccess: dismiss.callAsFunction
        )
    }
}
