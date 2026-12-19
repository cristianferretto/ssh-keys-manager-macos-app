import SwiftUI

/// Row-level actions presented by the config list's context menu. Built by the
/// area view on top of the shared model; the list and rows stay model-free.
struct SSHConfigRowActions {
    /// False while the app runs in read-only mode: every config mutation
    /// (add, edit, duplicate, delete) writes to the existing config file and
    /// disables in every entry point.
    let canMutateExistingFiles: Bool
    let canOpenInTerminal: (SSHConfigEntry) -> Bool
    let openInTerminal: (SSHConfigEntry) -> Void
    let edit: (SSHConfigEntry) -> Void
    let duplicate: (SSHConfigEntry) -> Void
    let delete: (SSHConfigEntry) -> Void
    let renameCategory: (String) -> Void
}
