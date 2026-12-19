import Foundation

struct SSHConfigHostSaveRequest: Hashable, Sendable {
    var host: String
    var properties: [SSHConfigHostPropertyValue]
    var category: String? = nil

    nonisolated var trimmedHost: String {
        host.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated var trimmedCategory: String? {
        SSHConfigCategoryTag.normalizedCategory(category)
    }

    nonisolated var writableProperties: [SSHConfigHostPropertyValue] {
        properties.filter {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}
