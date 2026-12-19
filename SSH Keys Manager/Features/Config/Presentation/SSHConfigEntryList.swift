import SwiftUI

struct SSHConfigEntryList: View {
    let entries: [SSHConfigEntry]
    let showsCategorySections: Bool
    let categorySections: [SSHConfigCategorySection]
    let isLoading: Bool
    let errorMessage: String?
    /// Rendered in place of the list when nothing is displayed (HIG M2):
    /// the area view selects between the no-hosts call to action and the
    /// filtered-empty hint.
    let emptyStateContent: AppEmptyStateContent
    let hostStatuses: [SSHConfigEntry.ID: SSHConfigHostReachabilityStatus]
    let rowActions: SSHConfigRowActions
    @Binding var selectedEntryID: SSHConfigEntry.ID?

    var body: some View {
        Group {
            if isLoading {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.small)

                    Text("Loading SSH config...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                AppEmptyStateView(
                    content: AppEmptyStateContent(
                        title: "Unable to Load Config",
                        message: errorMessage,
                        systemImage: "exclamationmark.triangle"
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                AppSidebarEmptyStateView(content: emptyStateContent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedEntryID) {
                    if showsCategorySections {
                        ForEach(categorySections) { section in
                            Section {
                                ForEach(section.entries) { entry in
                                    entryRow(entry)
                                }
                            } header: {
                                HStack(spacing: 6) {
                                    Text(section.title)
                                    Spacer(minLength: 4)
                                    Text("\(section.entries.count)")
                                        .foregroundStyle(.tertiary)
                                }
                                .contextMenu {
                                    if let category = section.category {
                                        Button("Rename \"\(category)\"…") {
                                            rowActions.renameCategory(category)
                                        }
                                        .disabled(!rowActions.canMutateExistingFiles)
                                    }
                                }
                            }
                        }
                    } else {
                        ForEach(entries) { entry in
                            entryRow(entry)
                        }
                    }
                }
                .listStyle(.sidebar)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func entryRow(_ entry: SSHConfigEntry) -> some View {
        SSHConfigRow(entry: entry, status: hostStatuses[entry.id])
            .tag(entry.id)
            .contextMenu {
                contextMenu(for: entry)
            }
    }

    /// Mirrors the detail view's Open in Terminal / Edit / Duplicate / Delete
    /// actions. Mutating actions write to the existing config file and disable
    /// in read-only mode; opening Terminal stays available in read-only mode.
    @ViewBuilder
    private func contextMenu(for entry: SSHConfigEntry) -> some View {
        Button("Open in Terminal") {
            rowActions.openInTerminal(entry)
        }
        .disabled(!rowActions.canOpenInTerminal(entry))

        Divider()

        Button("Edit…") {
            rowActions.edit(entry)
        }
        .disabled(!rowActions.canMutateExistingFiles)

        Button("Duplicate") {
            rowActions.duplicate(entry)
        }
        .disabled(!rowActions.canMutateExistingFiles)

        Divider()

        Button("Delete…", role: .destructive) {
            rowActions.delete(entry)
        }
        .disabled(!rowActions.canMutateExistingFiles)
    }
}
