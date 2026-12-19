import SwiftUI

struct CreateSSHConfigGroupView: View {
    private let modalHorizontalPadding: CGFloat = 24

    let configPath: String
    let existingCategories: [String]
    let onCreate: @MainActor (String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var categoryName = ""
    @State private var submitController = AsyncActionController()

    var body: some View {
        AppSheetScaffold(
            title: "New Category",
            subtitle: configPath,
            systemImage: "folder.badge.plus",
            width: 460,
            confirmTitle: "Create Category",
            canConfirm: canCreate,
            controller: submitController,
            onConfirm: submit
        ) {
            VStack(alignment: .leading, spacing: 12) {
                AppFormCapsule {
                    GridRow {
                        AppFormFieldLabel(title: "Category name")
                        AppFormTextField("e.g. Production", text: $categoryName, showsLabel: false)
                    }
                }

                FormHintText(
                    text: "Adds a #SCE_GROUP comment to your SSH config. You can assign hosts to this category right away or later."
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

    private var trimmedName: String {
        categoryName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var validationMessage: String? {
        if !trimmedName.isEmpty, existingCategories.contains(trimmedName) {
            return "A category named \"\(trimmedName)\" already exists."
        }

        return nil
    }

    private var canCreate: Bool {
        !submitController.isPerforming
            && !trimmedName.isEmpty
            && validationMessage == nil
    }

    private func submit() {
        guard canCreate else {
            return
        }

        let targetName = trimmedName
        submitController.run(
            operation: {
                try await onCreate(targetName)
            },
            onSuccess: dismiss.callAsFunction
        )
    }
}
