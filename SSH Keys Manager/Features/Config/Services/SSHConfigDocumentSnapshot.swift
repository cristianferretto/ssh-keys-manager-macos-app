import Foundation

/// Host-block mutations on a parsed config snapshot: append, replace, and
/// remove entries, plus the fingerprint/line-number matching that locates
/// the affected block. Lives beside the document types it serves.
extension SSHConfigDocumentSnapshot {
    nonisolated func applying(
        _ mutation: SSHConfigMutation,
        configPath: String,
        lineEnding: String,
        propertyIndentation: SSHConfigHostPropertyIndentation
    ) throws -> SSHConfigDocumentSnapshot {
        switch mutation {
        case .add(let request):
            let (snapshotWithGroup, groupID) = try ensuringCategoryGroup(
                named: request.trimmedCategory,
                lineEnding: lineEnding
            )
            let renderedEntry = try SSHConfigWriter.renderedEntry(
                for: request,
                categoryGroupID: groupID,
                lineEnding: lineEnding,
                propertyIndentation: propertyIndentation
            )
            return try snapshotWithGroup.appendingHost(
                with: renderedEntry,
                configPath: configPath,
                lineEnding: lineEnding
            )
        case .update(let entry, let request):
            let (snapshotWithGroup, groupID) = try ensuringCategoryGroup(
                named: request.trimmedCategory,
                lineEnding: lineEnding
            )
            let renderedEntry = try SSHConfigWriter.renderedEntry(
                for: request,
                categoryGroupID: groupID,
                lineEnding: lineEnding,
                propertyIndentation: propertyIndentation
            )
            return try snapshotWithGroup.replacingHost(
                matching: entry,
                with: renderedEntry,
                configPath: configPath
            )
        case .delete(let entry):
            return try removingHost(matching: entry)
        case .createCategoryGroup(let name):
            return try creatingCategoryGroup(named: name, lineEnding: lineEnding)
        case .renameCategoryGroup(let oldName, let newName):
            return try renamingCategoryGroup(from: oldName, to: newName, lineEnding: lineEnding)
        }
    }

    nonisolated private func creatingCategoryGroup(
        named rawName: String,
        lineEnding: String
    ) throws -> SSHConfigDocumentSnapshot {
        guard let name = SSHConfigCategoryTag.normalizedCategory(rawName) else {
            throw SSHConfigWriterError.emptyCategory
        }

        guard !name.contains(where: \.isNewline) else {
            throw SSHConfigWriterError.invalidCategory
        }

        if categoryGroups.contains(where: { $0.name == name })
            || entries.contains(where: { $0.category == name }) {
            throw SSHConfigWriterError.duplicateCategory(name)
        }

        let (updatedSnapshot, _) = try ensuringCategoryGroup(named: name, lineEnding: lineEnding)
        return updatedSnapshot
    }

    nonisolated private func renamingCategoryGroup(
        from rawOldName: String,
        to rawNewName: String,
        lineEnding: String
    ) throws -> SSHConfigDocumentSnapshot {
        guard let oldName = SSHConfigCategoryTag.normalizedCategory(rawOldName) else {
            throw SSHConfigWriterError.categoryGroupNotFound(rawOldName)
        }

        guard let newName = SSHConfigCategoryTag.normalizedCategory(rawNewName) else {
            throw SSHConfigWriterError.emptyCategory
        }

        guard !newName.contains(where: \.isNewline) else {
            throw SSHConfigWriterError.invalidCategory
        }

        if oldName == newName {
            return self
        }

        if categoryGroups.contains(where: { $0.name == newName })
            || entries.contains(where: { $0.category == newName }) {
            throw SSHConfigWriterError.duplicateCategory(newName)
        }

        var updatedSegments = segments
        var didRename = false

        // 1. Rename matching #SCE_GROUP:<UUID>:::<oldName> definitions (preserving UUIDs).
        for segmentIndex in updatedSegments.indices {
            guard case .text(let text) = updatedSegments[segmentIndex] else {
                continue
            }

            let lines = SSHConfigLineRecord.split(text)
            var segmentChanged = false
            let updatedLines = lines.map { line -> String in
                guard let group = SSHConfigCategoryTag.parseGroupDefinition(from: line.content),
                      group.name == oldName else {
                    return line.rawText
                }

                segmentChanged = true
                didRename = true
                let leadingWhitespace = String(line.content.prefix { $0 == " " || $0 == "\t" })
                let rendered = SSHConfigCategoryTag.renderedGroupDefinition(id: group.id, name: newName)
                return leadingWhitespace + rendered + line.lineEnding
            }

            if segmentChanged {
                updatedSegments[segmentIndex] = .text(updatedLines.joined())
            }
        }

        // 2. Also update any legacy inline #SCE_GROUP::::<oldName> comments inside host blocks.
        for segmentIndex in updatedSegments.indices {
            guard case .host(let block) = updatedSegments[segmentIndex] else {
                continue
            }

            let lines = SSHConfigLineRecord.split(block.rawText)
            var blockChanged = false
            let updatedLines = lines.map { line -> String in
                guard SSHConfigCategoryTag.parseLegacyInlineCategory(from: line.content) == oldName else {
                    return line.rawText
                }

                blockChanged = true
                didRename = true
                let leadingWhitespace = String(line.content.prefix { $0 == " " || $0 == "\t" })
                return leadingWhitespace + SSHConfigCategoryTag.legacyInlinePrefix + newName + line.lineEnding
            }

            if blockChanged {
                let updatedRawText = updatedLines.joined()
                let updatedEntry = SSHConfigEntry(
                    id: block.entry.id,
                    host: block.entry.host,
                    lineNumber: block.entry.lineNumber,
                    fields: block.entry.fields,
                    sourceFingerprint: block.entry.sourceFingerprint,
                    category: newName,
                    categoryGroupID: block.entry.categoryGroupID
                )
                updatedSegments[segmentIndex] = .host(
                    SSHConfigHostBlockSnapshot(entry: updatedEntry, rawText: updatedRawText)
                )
            }
        }

        guard didRename else {
            throw SSHConfigWriterError.categoryGroupNotFound(oldName)
        }

        let updatedGroups = categoryGroups.map { group in
            group.name == oldName
                ? SSHConfigCategoryGroup(id: group.id, name: newName)
                : group
        }

        return SSHConfigDocumentSnapshot(segments: updatedSegments, categoryGroups: updatedGroups)
    }

    nonisolated private func ensuringCategoryGroup(
        named categoryName: String?,
        lineEnding: String
    ) throws -> (SSHConfigDocumentSnapshot, String?) {
        guard let categoryName else {
            return (self, nil)
        }

        guard !categoryName.contains(where: \.isNewline) else {
            throw SSHConfigWriterError.invalidCategory
        }

        if let existingGroup = categoryGroups.first(where: { $0.name == categoryName }) {
            return (self, existingGroup.id)
        }

        let newGroup = SSHConfigCategoryGroup(
            id: UUID().uuidString,
            name: categoryName
        )
        let definitionLine = SSHConfigCategoryTag.renderedGroupDefinition(
            id: newGroup.id,
            name: newGroup.name
        ) + lineEnding

        var updatedSegments = segments
        var inserted = false

        // Insert right after the last existing #SCE_GROUP: definition if present.
        for segmentIndex in updatedSegments.indices.reversed() {
            guard case .text(let text) = updatedSegments[segmentIndex] else {
                continue
            }

            let lines = SSHConfigLineRecord.split(text)
            guard let lastGroupLineIndex = lines.lastIndex(where: {
                SSHConfigCategoryTag.parseGroupDefinition(from: $0.content) != nil
            }) else {
                continue
            }

            var updatedLines = lines.map(\.rawText)
            if lines[lastGroupLineIndex].lineEnding.isEmpty {
                updatedLines[lastGroupLineIndex] += lineEnding
            }
            updatedLines.insert(definitionLine, at: lastGroupLineIndex + 1)
            updatedSegments[segmentIndex] = .text(updatedLines.joined())
            inserted = true
            break
        }

        if !inserted {
            if updatedSegments.isEmpty {
                updatedSegments.append(.text(definitionLine))
            } else if case .text(let firstText) = updatedSegments[0] {
                let separator = firstText.hasPrefix("\n") || firstText.hasPrefix("\r") ? "" : lineEnding
                updatedSegments[0] = .text(definitionLine + separator + firstText)
            } else {
                updatedSegments.insert(.text(definitionLine + lineEnding), at: 0)
            }
        }

        var updatedGroups = categoryGroups
        updatedGroups.append(newGroup)
        return (
            SSHConfigDocumentSnapshot(segments: updatedSegments, categoryGroups: updatedGroups),
            newGroup.id
        )
    }

    nonisolated func appendingHost(
        with renderedEntry: String,
        configPath: String,
        lineEnding: String
    ) throws -> SSHConfigDocumentSnapshot {
        let appendedBlock = try hostBlock(from: renderedEntry, configPath: configPath)
        var updatedSegments = segments
        let separator = SSHConfigWriter.appendSeparator(for: renderedContents(), lineEnding: lineEnding)

        if !separator.isEmpty {
            updatedSegments.append(.text(separator))
        }

        updatedSegments.append(.host(appendedBlock))
        return SSHConfigDocumentSnapshot(segments: updatedSegments, categoryGroups: categoryGroups)
    }

    nonisolated func replacingHost(
        matching entry: SSHConfigEntry,
        with renderedEntry: String,
        configPath: String
    ) throws -> SSHConfigDocumentSnapshot {
        let replacementBlock = try hostBlock(from: renderedEntry, configPath: configPath)
        let replacementIndex = try matchingHostIndex(for: entry)
        var updatedSegments = segments
        updatedSegments[replacementIndex] = .host(replacementBlock)
        return SSHConfigDocumentSnapshot(segments: updatedSegments, categoryGroups: categoryGroups)
    }

    nonisolated func removingHost(matching entry: SSHConfigEntry) throws -> SSHConfigDocumentSnapshot {
        let removalIndex = try matchingHostIndex(for: entry)
        var updatedSegments = segments
        updatedSegments.remove(at: removalIndex)
        updatedSegments = mergeAdjacentTextSegments(updatedSegments)
        updatedSegments = normalizeWhitespaceOnlyTextSegments(updatedSegments)
        return SSHConfigDocumentSnapshot(segments: updatedSegments, categoryGroups: categoryGroups)
    }

    nonisolated private func mergeAdjacentTextSegments(_ segments: [SSHConfigDocumentSegment]) -> [SSHConfigDocumentSegment] {
        var mergedSegments: [SSHConfigDocumentSegment] = []

        for segment in segments {
            switch (mergedSegments.last, segment) {
            case (.some(.text(let previousText)), .text(let nextText)):
                mergedSegments.removeLast()
                mergedSegments.append(.text(previousText + nextText))
            default:
                mergedSegments.append(segment)
            }
        }

        return mergedSegments
    }

    nonisolated private func normalizeWhitespaceOnlyTextSegments(_ segments: [SSHConfigDocumentSegment]) -> [SSHConfigDocumentSegment] {
        segments.enumerated().map { index, segment in
            guard case .text(let text) = segment else {
                return segment
            }

            let lines = SSHConfigLineRecord.split(text)
            let previousIsHost = if index > 0 {
                if case .host = segments[index - 1] {
                    true
                } else {
                    false
                }
            } else {
                false
            }
            let nextIsHost = if index < segments.index(before: segments.endIndex) {
                if case .host = segments[index + 1] {
                    true
                } else {
                    false
                }
            } else {
                false
            }

            if lines.contains(where: { !$0.isBlank }) {
                guard nextIsHost else {
                    return segment
                }

                let trailingBlankCount = lines.reversed().prefix(while: { $0.isBlank }).count
                guard trailingBlankCount > 1 else {
                    return segment
                }

                let keptBlankLine = lines[lines.count - trailingBlankCount]
                let normalizedText = lines.dropLast(trailingBlankCount).map(\.rawText).joined() + keptBlankLine.rawText
                return .text(normalizedText)
            }

            if previousIsHost && nextIsHost {
                if let separatorLine = lines.first(where: \.isBlank) {
                    return .text(separatorLine.rawText)
                }

                return .text("")
            }

            if previousIsHost || nextIsHost {
                return .text("")
            }

            return segment
        }
    }

    nonisolated private func matchingHostIndex(for entry: SSHConfigEntry) throws -> Int {
        let fingerprintMatchedIndexes = segments.indices.filter { index in
            guard case .host(let block) = segments[index] else {
                return false
            }

            return block.entry.host == entry.host
                && block.entry.sourceFingerprint == entry.sourceFingerprint
        }

        switch fingerprintMatchedIndexes.count {
        case 1:
            return fingerprintMatchedIndexes[0]
        case 0:
            throw SSHConfigWriterError.hostBlockNotFound
        default:
            let lineMatchedIndexes = fingerprintMatchedIndexes.filter { index in
                guard case .host(let block) = segments[index] else {
                    return false
                }

                return block.entry.lineNumber == entry.lineNumber
            }

            guard lineMatchedIndexes.count == 1 else {
                throw SSHConfigWriterError.hostBlockNotFound
            }

            return lineMatchedIndexes[0]
        }
    }

    nonisolated private func hostBlock(
        from renderedEntry: String,
        configPath: String
    ) throws -> SSHConfigHostBlockSnapshot {
        let replacementSnapshot = SSHConfigParser.parseDocument(renderedEntry, configPath: configPath)
        guard replacementSnapshot.segments.count == 1,
              case .host(let replacementBlock) = replacementSnapshot.segments[0] else {
            throw SSHConfigWriterError.hostBlockNotFound
        }

        return replacementBlock
    }
}


struct SSHConfigDocumentSnapshot: Equatable {
    var segments: [SSHConfigDocumentSegment]
    var categoryGroups: [SSHConfigCategoryGroup] = []

    nonisolated var entries: [SSHConfigEntry] {
        segments.compactMap {
            guard case .host(let block) = $0 else {
                return nil
            }

            return block.entry
        }
    }

    nonisolated func renderedContents(
        normalizingHostIndentation: Bool = false,
        propertyIndent: String = SSHConfigWriter.propertyIndent
    ) -> String {
        segments.map {
            $0.renderedRawText(
                normalizingHostIndentation: normalizingHostIndentation,
                propertyIndent: propertyIndent
            )
        }.joined()
    }
}
