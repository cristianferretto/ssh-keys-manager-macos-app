import Foundation

struct SSHConfigCategoryGroup: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
}

enum SSHConfigCategoryTag {
    nonisolated static let groupDefinitionPrefix = "#SCE_GROUP:"
    nonisolated static let groupDefinitionSeparator = ":::"
    nonisolated static let hostGroupPrefix = "#SCEGroup"
    nonisolated static let legacyInlinePrefix = "#SCE_GROUP::::"

    nonisolated static func parseGroupDefinition(from lineContent: String) -> SSHConfigCategoryGroup? {
        let trimmed = lineContent.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(groupDefinitionPrefix) else {
            return nil
        }

        let payload = String(trimmed.dropFirst(groupDefinitionPrefix.count))
        guard let separatorRange = payload.range(of: groupDefinitionSeparator) else {
            return nil
        }

        let groupID = String(payload[..<separatorRange.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let groupName = String(payload[separatorRange.upperBound...])
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !groupID.isEmpty, !groupName.isEmpty else {
            return nil
        }

        return SSHConfigCategoryGroup(id: groupID, name: groupName)
    }

    nonisolated static func parseHostGroupID(from lineContent: String) -> String? {
        let trimmed = lineContent.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(hostGroupPrefix) else {
            return nil
        }

        let remainder = trimmed.dropFirst(hostGroupPrefix.count)
        guard let firstChar = remainder.first, firstChar == " " || firstChar == "\t" else {
            return nil
        }

        let groupID = remainder.trimmingCharacters(in: .whitespacesAndNewlines)
        return groupID.isEmpty ? nil : groupID
    }

    /// Backwards-compatible parser for inline `#SCE_GROUP::::<Name>` comments.
    nonisolated static func parseLegacyInlineCategory(from lineContent: String) -> String? {
        let trimmed = lineContent.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(legacyInlinePrefix) else {
            return nil
        }

        return normalizedCategory(String(trimmed.dropFirst(legacyInlinePrefix.count)))
    }

    nonisolated static func normalizedCategory(_ rawValue: String?) -> String? {
        guard let rawValue else {
            return nil
        }

        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    nonisolated static func renderedGroupDefinition(id: String, name: String) -> String {
        "\(groupDefinitionPrefix)\(id)\(groupDefinitionSeparator)\(name)"
    }

    nonisolated static func renderedHostGroupLine(id: String) -> String {
        "\(hostGroupPrefix) \(id)"
    }
}

enum SSHConfigCategoryFilter: Hashable, Sendable {
    case all
    case uncategorized
    case category(String)

    nonisolated func matches(_ entry: SSHConfigEntry) -> Bool {
        switch self {
        case .all:
            return true
        case .uncategorized:
            return entry.category == nil
        case .category(let target):
            return entry.category == target
        }
    }
}

struct SSHConfigCategorySection: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let category: String?
    let entries: [SSHConfigEntry]

    nonisolated static func sections(from entries: [SSHConfigEntry]) -> [SSHConfigCategorySection] {
        var groupedByCategory: [String: [SSHConfigEntry]] = [:]
        var uncategorized: [SSHConfigEntry] = []

        for entry in entries {
            if let category = entry.category {
                groupedByCategory[category, default: []].append(entry)
            } else {
                uncategorized.append(entry)
            }
        }

        let sortedCategories = groupedByCategory.keys.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }

        var result = sortedCategories.compactMap { category -> SSHConfigCategorySection? in
            guard let items = groupedByCategory[category], !items.isEmpty else {
                return nil
            }

            return SSHConfigCategorySection(
                id: "category:\(category)",
                title: category,
                category: category,
                entries: items
            )
        }

        if !uncategorized.isEmpty {
            result.append(
                SSHConfigCategorySection(
                    id: "uncategorized",
                    title: "Uncategorized",
                    category: nil,
                    entries: uncategorized
                )
            )
        }

        return result
    }
}
