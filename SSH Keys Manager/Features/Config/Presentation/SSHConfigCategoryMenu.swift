import SwiftUI

/// Config-area category grouping and filter menu, mirroring `SSHKeyFilterMenu`.
struct SSHConfigCategoryMenu: View {
    @Binding var selectedFilter: SSHConfigCategoryFilter
    @Binding var isGroupedByCategory: Bool
    let categories: [String]
    let totalCount: Int
    let uncategorizedCount: Int
    let countForCategory: (String) -> Int
    let canMutateCategories: Bool
    let onCreateCategory: () -> Void
    let onRenameCategory: () -> Void
    /// `false` renders a text label for use as a submenu inside the
    /// narrow-column "..." pull-down.
    var showsIconOnlyLabel = true

    var body: some View {
        Menu {
            Toggle("Group by Category", isOn: $isGroupedByCategory)

            Divider()

            Picker("Filter by Category", selection: $selectedFilter) {
                Text("All (\(totalCount))")
                    .tag(SSHConfigCategoryFilter.all)

                ForEach(categories, id: \.self) { category in
                    Text("\(category) (\(countForCategory(category)))")
                        .tag(SSHConfigCategoryFilter.category(category))
                }

                if uncategorizedCount > 0, !categories.isEmpty {
                    Text("Uncategorized (\(uncategorizedCount))")
                        .tag(SSHConfigCategoryFilter.uncategorized)
                }
            }
            .pickerStyle(.inline)

            Divider()

            Button("New Category…", systemImage: "folder.badge.plus") {
                onCreateCategory()
            }
            .disabled(!canMutateCategories)

            Button("Rename Category…", systemImage: "pencil") {
                onRenameCategory()
            }
            .disabled(!canMutateCategories || categories.isEmpty)
        } label: {
            if showsIconOnlyLabel {
                Label("Categories", systemImage: iconSystemName)
                    .labelStyle(.iconOnly)
            } else {
                Label("Categories", systemImage: iconSystemName)
            }
        }
        .menuIndicator(showsIconOnlyLabel ? .hidden : .automatic)
        .help("Group and filter hosts by category")
    }

    private var iconSystemName: String {
        selectedFilter == .all
            ? "line.3.horizontal.decrease.circle"
            : "line.3.horizontal.decrease.circle.fill"
    }
}
