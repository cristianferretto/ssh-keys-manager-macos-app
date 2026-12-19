import Foundation

@MainActor
struct WorkspaceMutationRunner {
    private unowned let model: AppModel

    init(model: AppModel) {
        self.model = model
    }

    func runKeyMutation<T>(
        requiresWriteAccess: Bool = true,
        resetError: Bool = true,
        _ operation: (_ directoryPath: String) async throws -> T
    ) async throws -> T {
        try guardWriteAccessIfNeeded(requiresWriteAccess)
        let directoryPath = model.sshDirectoryPath
        return try await model.withKeyOperation(resetError: resetError) {
            try await operation(directoryPath)
        }
    }

    func runConfigMutation<T>(
        requiresWriteAccess: Bool = true,
        resetError: Bool = true,
        resetMissingFlag: Bool = true,
        _ operation: (_ directoryPath: String) async throws -> T
    ) async throws -> T {
        try guardWriteAccessIfNeeded(requiresWriteAccess)
        let directoryPath = model.sshDirectoryPath
        return try await model.withConfigOperation(
            resetError: resetError,
            resetMissingFlag: resetMissingFlag
        ) {
            try await operation(directoryPath)
        }
    }

    func isCurrentWorkspace(_ directoryPath: String) -> Bool {
        directoryPath == model.sshDirectoryPath
    }

    /// Restores the selection after a mutation while PRESERVING the user's
    /// current filter (owner round 8 F2): the target is selected when it is
    /// visible under the current filter; only when it is not (a freshly
    /// generated pair under "Other Files") does the filter move — to All,
    /// the owner's default (PR #17 remark 2), never a forced kind.
    func restoreSelectedKey(_ selectedKeyID: SSHKeyItem.ID) {
        if model.displayedKeys.contains(where: { $0.id == selectedKeyID }) {
            model.selectedKeyID = selectedKeyID
            return
        }

        model.selectedKeyList = .all
        if model.displayedKeys.contains(where: { $0.id == selectedKeyID }) {
            model.selectedKeyID = selectedKeyID
        } else {
            model.selectedKeyID = model.displayedKeys.first?.id
        }
    }

    func selectNextVisibleKey(afterDeletingAt previousIndex: Int) {
        let visibleKeys = model.displayedKeys

        if visibleKeys.isEmpty {
            model.selectedKeyID = nil
            return
        }

        let nextIndex = min(previousIndex, visibleKeys.count - 1)
        model.selectedKeyID = visibleKeys[nextIndex].id
    }

    func restoreSelectedConfigEntry(
        host: String? = nil,
        fallbackID: SSHConfigEntry.ID? = nil,
        preferLastHostMatch: Bool = false
    ) {
        let targetEntry: SSHConfigEntry?
        if let fallbackID,
           let matchedByID = model.originalConfigEntries.first(where: { $0.id == fallbackID }) {
            targetEntry = matchedByID
        } else if let host {
            targetEntry = preferLastHostMatch
                ? model.originalConfigEntries.last(where: { $0.host == host })
                : model.originalConfigEntries.first(where: { $0.host == host })
        } else {
            targetEntry = nil
        }

        if let targetEntry {
            if !model.selectedConfigCategoryFilter.matches(targetEntry) {
                model.selectedConfigCategoryFilter = .all
            }

            model.selectedConfigEntryID = targetEntry.id
            return
        }

        model.selectedConfigEntryID = model.displayedConfigEntries.first?.id
    }

    func selectNextConfigEntry(afterDeletingAt previousIndex: Int) {
        let visibleEntries = model.displayedConfigEntries
        guard !visibleEntries.isEmpty else {
            model.selectedConfigEntryID = nil
            return
        }

        let nextIndex = min(previousIndex, visibleEntries.count - 1)
        model.selectedConfigEntryID = visibleEntries[nextIndex].id
    }

    func invalidateConfigHostReachability() {
        model.invalidateConfigHostReachability()
    }

    private func guardWriteAccessIfNeeded(_ requiresWriteAccess: Bool) throws {
        guard requiresWriteAccess, model.isReadOnlyModeEnabled else {
            return
        }

        model.rejectReadOnlyModeMutation()
        throw ReadOnlyModeRestrictionError.unavailable
    }
}
