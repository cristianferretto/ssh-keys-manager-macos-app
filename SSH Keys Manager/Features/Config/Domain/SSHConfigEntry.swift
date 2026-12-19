import Foundation

struct SSHConfigEntry: Identifiable, Hashable {
    let id: String
    let host: String
    let lineNumber: Int
    let fields: [SSHConfigField]
    let sourceFingerprint: String
    let category: String?
    let categoryGroupID: String?

    nonisolated init(
        id: String,
        host: String,
        lineNumber: Int = 0,
        fields: [SSHConfigField],
        sourceFingerprint: String = "",
        category: String? = nil,
        categoryGroupID: String? = nil
    ) {
        self.id = id
        self.host = host
        self.lineNumber = lineNumber
        self.fields = fields
        self.sourceFingerprint = sourceFingerprint
        self.category = SSHConfigCategoryTag.normalizedCategory(category)
        self.categoryGroupID = categoryGroupID
    }

    var hostName: String {
        fields.first { $0.normalizedName == "hostname" }?.value ?? host
    }

    var user: String? {
        fields.first { $0.normalizedName == "user" }?.value
    }

    nonisolated static func suggestedDuplicateHost(
        for host: String,
        existingHosts: Set<String>
    ) -> String {
        let baseCopy = "\(host)-copy"
        if !existingHosts.contains(baseCopy) {
            return baseCopy
        }

        var suffix = 2
        while existingHosts.contains("\(baseCopy)-\(suffix)") {
            suffix += 1
        }

        return "\(baseCopy)-\(suffix)"
    }

    static func fuzzyMatches(query: String, in entry: SSHConfigEntry) -> Bool {
        guard !query.isEmpty else { return true }

        if SSHKeyItem.fuzzyMatch(query: query, in: entry.hostName) { return true }
        if SSHKeyItem.fuzzyMatch(query: query, in: entry.host) { return true }

        if let category = entry.category, SSHKeyItem.fuzzyMatch(query: query, in: category) {
            return true
        }

        for field in entry.fields where field.normalizedName == "identityfile" {
            if SSHKeyItem.fuzzyMatch(query: query, in: field.value) { return true }
        }

        if let user = entry.user, SSHKeyItem.fuzzyMatch(query: query, in: user) { return true }

        return false
    }
}
