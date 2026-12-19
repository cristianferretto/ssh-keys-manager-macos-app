import SwiftUI

struct ConfigSheetContent: View {
    let sheet: SSHConfigSheet
    let model: AppModel

    var body: some View {
        switch sheet {
        case .add:
            AddSSHConfigHostView(
                configPath: SSHWorkspacePath.configDisplayPath(for: model.sshDirectoryPath),
                identityFileOptions: model.availableIdentityFileOptions,
                availableCategories: model.availableConfigCategories,
                initialCategory: activeFilterCategoryName,
                onSave: { request in
                    try await model.addConfigHost(request)
                }
            )
        case .edit(let entry):
            EditSSHConfigHostView(
                entry: entry,
                configPath: SSHWorkspacePath.configDisplayPath(for: model.sshDirectoryPath),
                identityFileOptions: model.availableIdentityFileOptions,
                availableCategories: model.availableConfigCategories,
                onSave: { request in
                    try await model.updateConfigHost(entry, with: request)
                }
            )
        case .delete(let entry):
            DeleteSSHConfigHostView(entry: entry) {
                model.selectedConfigEntryID = entry.id
                try await model.deleteSelectedConfigEntry()
            }
        case .createGroup:
            CreateSSHConfigGroupView(
                configPath: SSHWorkspacePath.configDisplayPath(for: model.sshDirectoryPath),
                existingCategories: model.availableConfigCategories,
                onCreate: { name in
                    try await model.createConfigCategoryGroup(named: name)
                }
            )
        case .renameGroup(let initialGroupName):
            RenameSSHConfigGroupView(
                configPath: SSHWorkspacePath.configDisplayPath(for: model.sshDirectoryPath),
                existingCategories: model.availableConfigCategories,
                initialGroupName: initialGroupName,
                onRename: { oldName, newName in
                    try await model.renameConfigCategoryGroup(from: oldName, to: newName)
                }
            )
        }
    }

    private var activeFilterCategoryName: String {
        if case .category(let name) = model.selectedConfigCategoryFilter {
            return name
        }

        return ""
    }
}
