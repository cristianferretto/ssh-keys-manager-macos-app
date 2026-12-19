import AppKit
import SwiftUI

/// Config app menu: the SSH config area's commands, complete (HIG H1): Add,
/// Edit, Delete for the selected entry, refresh, reachability, and the sort
/// order. Every entry mutation writes to the existing config file, so Add /
/// Edit / Delete disable in read-only mode; refresh and reachability checks
/// are read-only-safe.
struct ConfigMenuCommands: Commands {
    @Bindable var model: AppModel

    var body: some Commands {
        CommandMenu("Config") {
            Button("Add Host Entry…") {
                model.activeConfigSheet = .add
            }
            .keyboardShortcut("n", modifiers: .command)
            // Identical states with every other Add Host entry point
            // (owner round 8 F3): the toolbar Add button gates on the
            // missing config file too, so the menu item does as well.
            .disabled(model.isConfigFileMissing || model.isReadOnlyModeEnabled || model.hasActiveSheet)

            Button("Open in Terminal") {
                if let entry = model.selectedConfigEntry {
                    model.openConfigHostInTerminal(entry)
                }
            }
            .disabled(!model.canOpenSelectedConfigEntryInTerminal)

            Divider()

            Button("Edit Host…") {
                if let entry = model.selectedConfigEntry {
                    model.activeConfigSheet = .edit(entry)
                }
            }
            .disabled(!model.hasSelectedConfigEntry || model.isReadOnlyModeEnabled || model.hasActiveSheet)

            Button("Duplicate Host") {
                if let entry = model.selectedConfigEntry {
                    Task {
                        await model.duplicateConfigHost(entry)
                    }
                }
            }
            .disabled(!model.hasSelectedConfigEntry || model.isReadOnlyModeEnabled || model.hasActiveSheet)

            Button("Delete Host…", role: .destructive) {
                if let entry = model.selectedConfigEntry {
                    model.activeConfigSheet = .delete(entry)
                }
            }
            .disabled(!model.hasSelectedConfigEntry || model.isReadOnlyModeEnabled || model.hasActiveSheet)

            Divider()

            Button("Refresh Config") {
                model.loadConfig()
            }
            .keyboardShortcut("r", modifiers: .command)

            Button("Check Host Reachability") {
                model.checkConfigHostReachability()
            }

            Divider()

            Toggle("Group by Category", isOn: $model.isConfigGroupedByCategory)

            Button("New Category…") {
                model.activeConfigSheet = .createGroup
            }
            .disabled(model.isConfigFileMissing || model.isReadOnlyModeEnabled || model.hasActiveSheet)

            Button("Rename Category…") {
                let initialGroupName: String? = if case .category(let name) = model.selectedConfigCategoryFilter {
                    name
                } else {
                    nil
                }
                model.activeConfigSheet = .renameGroup(initialGroupName: initialGroupName)
            }
            .disabled(
                model.availableConfigCategories.isEmpty
                    || model.isConfigFileMissing
                    || model.isReadOnlyModeEnabled
                    || model.hasActiveSheet
            )

            Picker("Category", selection: $model.selectedConfigCategoryFilter) {
                Text("All (\(model.configEntries.count))")
                    .tag(SSHConfigCategoryFilter.all)

                ForEach(model.availableConfigCategories, id: \.self) { category in
                    Text("\(category) (\(model.configEntryCount(for: category)))")
                        .tag(SSHConfigCategoryFilter.category(category))
                }

                if model.uncategorizedConfigEntryCount > 0, !model.availableConfigCategories.isEmpty {
                    Text("Uncategorized (\(model.uncategorizedConfigEntryCount))")
                        .tag(SSHConfigCategoryFilter.uncategorized)
                }
            }
            .pickerStyle(.inline)

            Divider()

            Picker("Sort Order", selection: $model.configSortOrder) {
                ForEach(SSHConfigSortOrder.allCases) { order in
                    Text(order.title).tag(order)
                }
            }
            .pickerStyle(.inline)
        }
    }
}
