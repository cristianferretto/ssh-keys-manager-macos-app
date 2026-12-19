import CryptoKit
import Foundation

enum SSHConfigParser {
    nonisolated static func loadEntries(from directoryPath: String) throws -> [SSHConfigEntry] {
        let configURL = sshConfigURL(for: directoryPath)

        guard FileManager.default.fileExists(atPath: configURL.path) else {
            throw SSHConfigLoadError.fileMissing(path: SSHWorkspacePath.configDisplayPath(for: directoryPath))
        }

        let contents = try String(contentsOf: configURL, encoding: .utf8)
        return parseDocument(contents, configPath: configURL.path).entries
    }

    nonisolated private static func sshConfigURL(for directoryPath: String) -> URL {
        URL(fileURLWithPath: SSHWorkspacePath.normalizeDirectoryPath(directoryPath), isDirectory: true)
            .appendingPathComponent("config")
    }

    nonisolated static func parseDocument(_ contents: String, configPath: String) -> SSHConfigDocumentSnapshot {
        let lines = SSHConfigLineRecord.split(contents)

        var categoryGroups: [SSHConfigCategoryGroup] = []
        var groupNamesByID: [String: String] = [:]
        for line in lines {
            if let group = SSHConfigCategoryTag.parseGroupDefinition(from: line.content),
               groupNamesByID[group.id] == nil {
                groupNamesByID[group.id] = group.name
                categoryGroups.append(group)
            }
        }

        var segments: [SSHConfigDocumentSegment] = []
        var textBuffer = ""
        var current: PartialSSHConfigHostBlockSnapshot?

        func flushTextBuffer() {
            guard !textBuffer.isEmpty else {
                return
            }

            segments.append(.text(textBuffer))
            textBuffer = ""
        }

        func appendBlock(_ block: PartialSSHConfigHostBlockSnapshot) {
            guard let snapshot = block.snapshot(
                configPath: configPath,
                groupNamesByID: groupNamesByID
            ) else {
                return
            }

            segments.append(.host(snapshot))
        }

        func transitionOutOfBlock() {
            guard let current else {
                return
            }

            appendBlock(current)
            textBuffer += current.pendingTrailingTrivia
        }

        func extractLeadingLegacyCategoryFromTextBuffer() -> (rawText: String, category: String?) {
            let bufferedLines = SSHConfigLineRecord.split(textBuffer)
            guard !bufferedLines.isEmpty else {
                return ("", nil)
            }

            var splitIndex = bufferedLines.endIndex
            var resolvedCategory: String?

            while splitIndex > bufferedLines.startIndex {
                let candidateIndex = bufferedLines.index(before: splitIndex)
                let candidate = bufferedLines[candidateIndex]
                guard let parsedCategory = SSHConfigCategoryTag.parseLegacyInlineCategory(from: candidate.content) else {
                    break
                }

                if resolvedCategory == nil {
                    resolvedCategory = parsedCategory
                }
                splitIndex = candidateIndex
            }

            guard splitIndex < bufferedLines.endIndex else {
                return ("", nil)
            }

            let leadingRawText = bufferedLines[splitIndex...].map(\.rawText).joined()
            textBuffer = bufferedLines[..<splitIndex].map(\.rawText).joined()
            return (leadingRawText, resolvedCategory)
        }

        func startHostBlock(host: String, line: SSHConfigLineRecord) -> PartialSSHConfigHostBlockSnapshot {
            let leadingLegacy = extractLeadingLegacyCategoryFromTextBuffer()
            flushTextBuffer()
            return PartialSSHConfigHostBlockSnapshot(
                host: host,
                lineNumber: line.number,
                firstLine: line.rawText,
                leadingRawText: leadingLegacy.rawText,
                legacyCategory: leadingLegacy.category
            )
        }

        for line in lines {
            let directive = SSHConfigDirective(line.content)

            if var activeBlock = current {
                if directive?.key == "host" || directive?.key == "match" {
                    transitionOutOfBlock()
                    current = nil

                    if directive?.key == "host" {
                        current = startHostBlock(host: directive?.value ?? "", line: line)
                    } else {
                        textBuffer += line.rawText
                    }

                    continue
                }

                if let hostGroupID = SSHConfigCategoryTag.parseHostGroupID(from: line.content) {
                    activeBlock = activeBlock.confirmPendingTrivia()
                    activeBlock.append(line.rawText)
                    activeBlock.setCategoryGroupID(hostGroupID)
                    current = activeBlock
                    continue
                }

                if line.isTrivia {
                    current = activeBlock.appendingPendingTrivia(line.rawText)
                    continue
                }

                activeBlock = activeBlock.confirmPendingTrivia()
                activeBlock.append(line.rawText)

                if let directive {
                    activeBlock.apply(directive)
                }

                current = activeBlock
                continue
            }

            guard let directive, directive.key == "host" else {
                textBuffer += line.rawText
                continue
            }

            current = startHostBlock(host: directive.value, line: line)
        }

        if let current {
            appendBlock(current)
            textBuffer += current.pendingTrailingTrivia
        }

        flushTextBuffer()
        return SSHConfigDocumentSnapshot(segments: segments, categoryGroups: categoryGroups)
    }
}

private struct PartialSSHConfigHostBlockSnapshot {
    let host: String
    let lineNumber: Int
    private(set) var rawText: String
    private(set) var pendingTrailingTrivia: String
    private(set) var categoryGroupID: String?
    private(set) var legacyCategory: String?
    var fields: [SSHConfigField]

    nonisolated init(
        host: String,
        lineNumber: Int,
        firstLine: String,
        leadingRawText: String = "",
        legacyCategory: String? = nil
    ) {
        self.host = host
        self.lineNumber = lineNumber
        rawText = leadingRawText + firstLine
        pendingTrailingTrivia = ""
        self.categoryGroupID = nil
        self.legacyCategory = legacyCategory
        self.fields = [
            SSHConfigField(
                id: "\(lineNumber):host",
                name: "Host",
                value: host,
                normalizedName: "host"
            )
        ]
    }

    nonisolated mutating func append(_ text: String) {
        rawText += text
    }

    nonisolated mutating func setCategoryGroupID(_ groupID: String) {
        categoryGroupID = groupID
    }

    nonisolated func appendingPendingTrivia(_ text: String) -> Self {
        var copy = self
        copy.pendingTrailingTrivia += text
        return copy
    }

    nonisolated func confirmPendingTrivia() -> Self {
        var copy = self
        for triviaLine in SSHConfigLineRecord.split(copy.pendingTrailingTrivia) {
            if let parsedLegacy = SSHConfigCategoryTag.parseLegacyInlineCategory(from: triviaLine.content) {
                copy.legacyCategory = parsedLegacy
            }
        }
        copy.rawText += copy.pendingTrailingTrivia
        copy.pendingTrailingTrivia = ""
        return copy
    }

    nonisolated mutating func apply(_ directive: SSHConfigDirective) {
        fields.append(
            SSHConfigField(
                id: "\(lineNumber):\(fields.count):\(directive.key)",
                name: directive.name,
                value: directive.value,
                normalizedName: directive.key
            )
        )
    }

    nonisolated func snapshot(
        configPath: String,
        groupNamesByID: [String: String]
    ) -> SSHConfigHostBlockSnapshot? {
        guard !host.isEmpty else {
            return nil
        }

        let resolvedCategory: String?
        if let categoryGroupID {
            resolvedCategory = groupNamesByID[categoryGroupID] ?? legacyCategory
        } else {
            resolvedCategory = legacyCategory
        }

        let fingerprint = SHA256.hash(data: Data(rawText.utf8))
            .map { Self.paddedHex($0) }
            .joined()
        let entry = SSHConfigEntry(
            id: "\(configPath):\(lineNumber):\(host)",
            host: host,
            lineNumber: lineNumber,
            fields: fields,
            sourceFingerprint: fingerprint,
            category: resolvedCategory,
            categoryGroupID: categoryGroupID
        )
        return SSHConfigHostBlockSnapshot(entry: entry, rawText: rawText)
    }

    /// Two-digit lowercase hex per byte, matching the previous
    /// `String(format: "%02x")` encoding of the source fingerprint.
    private nonisolated static func paddedHex(_ byte: UInt8) -> String {
        let hex = String(byte, radix: 16)
        return hex.count == 1 ? "0" + hex : hex
    }
}
