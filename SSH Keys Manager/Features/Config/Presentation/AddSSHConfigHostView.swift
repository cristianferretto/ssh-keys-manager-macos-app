import SwiftUI

struct AddSSHConfigHostView: View {
    let configPath: String
    let identityFileOptions: [SSHConfigIdentityFileOption]
    let availableCategories: [String]
    let initialCategory: String
    let onSave: @MainActor (SSHConfigHostSaveRequest) async throws -> Void

    var body: some View {
        SSHConfigHostEditorView(
            mode: .add,
            configPath: configPath,
            identityFileOptions: identityFileOptions,
            availableCategories: availableCategories,
            initialHost: "",
            initialCategory: initialCategory,
            initialProperties: [
                .init(name: "HostName"),
                .init(name: "User"),
                .init(name: "Port"),
                .init(name: "IdentityFile")
            ],
            onSave: onSave
        )
    }
}
