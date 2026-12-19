import AppKit
import Foundation

nonisolated protocol SSHTerminalLaunching: Sendable {
    func openSSHConnection(for entry: SSHConfigEntry, sshDirectoryPath: String) async throws
}

nonisolated enum SSHTerminalLaunchError: LocalizedError, Equatable, Sendable {
    case unconnectableHost(String)
    case terminalAppUnavailable
    case failedToLaunch(String)

    var errorDescription: String? {
        switch self {
        case .unconnectableHost(let host):
            return "Host pattern \"\(host)\" cannot be opened directly in Terminal."
        case .terminalAppUnavailable:
            return "Unable to locate Terminal.app on this Mac."
        case .failedToLaunch(let details):
            return "Unable to open Terminal: \(details)"
        }
    }
}

nonisolated enum SSHTerminalCommandBuilder {
    private static let wildcardCharacters = CharacterSet(charactersIn: "*?!")
    private static let safeShellCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-/@:=+"
    )

    static func connectableHostAlias(for entry: SSHConfigEntry) -> String? {
        connectableHostAlias(from: entry.host)
    }

    static func connectableHostAlias(from hostPattern: String) -> String? {
        let tokens = hostPattern
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)

        return tokens.first { token in
            !token.isEmpty && token.rangeOfCharacter(from: wildcardCharacters) == nil
        }
    }

    static func shellEscaped(_ value: String) -> String {
        guard !value.isEmpty else {
            return "''"
        }

        if value.rangeOfCharacter(from: safeShellCharacters.inverted) == nil {
            return value
        }

        let escaped = value.replacing("'", with: "'\\''")
        return "'\(escaped)'"
    }

    static func command(for entry: SSHConfigEntry, sshDirectoryPath: String) -> String? {
        guard let alias = connectableHostAlias(for: entry) else {
            return nil
        }

        let normalizedDirectory = SSHWorkspacePath.normalizeDirectoryPath(sshDirectoryPath)
        if normalizedDirectory != SSHWorkspacePath.defaultDirectoryPath {
            let configPath = URL(fileURLWithPath: normalizedDirectory, isDirectory: true)
                .appendingPathComponent("config")
                .path
            return "ssh -F \(shellEscaped(configPath)) \(shellEscaped(alias))"
        }

        return "ssh \(shellEscaped(alias))"
    }
}

nonisolated struct SSHTerminalLauncher: SSHTerminalLaunching {
    func openSSHConnection(for entry: SSHConfigEntry, sshDirectoryPath: String) async throws {
        guard let command = SSHTerminalCommandBuilder.command(
            for: entry,
            sshDirectoryPath: sshDirectoryPath
        ) else {
            throw SSHTerminalLaunchError.unconnectableHost(entry.host)
        }

        if await launchViaAppleScript(command: command) {
            return
        }

        try await launchViaCommandFile(command: command)
    }

    private func launchViaAppleScript(command: String) async -> Bool {
        let script = """
        on run argv
            set sshCommand to item 1 of argv
            tell application "Terminal"
                activate
                do script sshCommand
            end tell
        end run
        """

        guard let result = try? await ProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/osascript"),
            arguments: ["-e", script, "--", command],
            timeout: 10
        ) else {
            return false
        }

        return result.terminationStatus == 0
    }

    private func launchViaCommandFile(command: String) async throws {
        let terminalURL = await MainActor.run {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
                ?? URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        }

        guard FileManager.default.fileExists(atPath: terminalURL.path) else {
            throw SSHTerminalLaunchError.terminalAppUnavailable
        }

        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ssh-keys-manager-\(UUID().uuidString).command")
        let scriptContents = """
        #!/bin/sh
        rm -f "$0"
        exec \(command)
        """

        do {
            try scriptContents.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: NSNumber(value: 0o700)],
                ofItemAtPath: scriptURL.path
            )
        } catch {
            try? FileManager.default.removeItem(at: scriptURL)
            throw SSHTerminalLaunchError.failedToLaunch(error.localizedDescription)
        }

        do {
            try await openFileInTerminal(scriptURL: scriptURL, terminalURL: terminalURL)
        } catch {
            try? FileManager.default.removeItem(at: scriptURL)
            throw SSHTerminalLaunchError.failedToLaunch(error.localizedDescription)
        }
    }

    @MainActor
    private func openFileInTerminal(scriptURL: URL, terminalURL: URL) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try await NSWorkspace.shared.open(
            [scriptURL],
            withApplicationAt: terminalURL,
            configuration: configuration
        )
    }
}
