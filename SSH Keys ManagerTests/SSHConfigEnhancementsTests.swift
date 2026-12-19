import XCTest
@testable import SSH_Keys_Manager

final class SSHConfigEnhancementsTests: XCTestCase {
    private var temporaryDirectories: [URL] = []

    override func tearDownWithError() throws {
        for directory in temporaryDirectories {
            try? FileManager.default.removeItem(at: directory)
        }
        temporaryDirectories.removeAll()
        try super.tearDownWithError()
    }

    // MARK: Categories (#SCE_GROUP:<UUID>:::<Name> + #SCEGroup <UUID>)

    func testParserLinksSCEGroupDefinitionsAndHostSCEGroupComments() {
        let groupID = "369E05A5-CFA5-4015-B86A-BCFD359ECE87"
        let secondGroupID = "AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE"
        let contents = """
        # Top file comment
        #SCE_GROUP:\(groupID):::Nome do Grupo
        #SCE_GROUP:\(secondGroupID):::Databases

        Host ferretto
        \tUser ferretto
        \tHostName host
        \tPort 1157
        \tIdentityFile ~/.ssh/id_ferretto
        \t#SCEGroup \(groupID)

        Host db-main
            #SCEGroup \(secondGroupID)
            HostName 10.10.0.20
            User postgres

        Host standalone
            HostName 192.168.1.5
        """

        let snapshot = SSHConfigParser.parseDocument(contents, configPath: "/tmp/config")

        XCTAssertEqual(snapshot.categoryGroups.count, 2)
        XCTAssertEqual(snapshot.entries.count, 3)

        XCTAssertEqual(snapshot.entries[0].host, "ferretto")
        XCTAssertEqual(snapshot.entries[0].category, "Nome do Grupo")
        XCTAssertEqual(snapshot.entries[0].categoryGroupID, groupID)

        XCTAssertEqual(snapshot.entries[1].host, "db-main")
        XCTAssertEqual(snapshot.entries[1].category, "Databases")
        XCTAssertEqual(snapshot.entries[1].categoryGroupID, secondGroupID)

        XCTAssertEqual(snapshot.entries[2].host, "standalone")
        XCTAssertNil(snapshot.entries[2].category)
        XCTAssertNil(snapshot.entries[2].categoryGroupID)
    }

    func testParserRemainsBackwardsCompatibleWithLegacyInlineCategoryComment() {
        let contents = """
        #SCE_GROUP::::br52-cp
        Host legacy-web
            HostName 10.10.0.10
        """

        let snapshot = SSHConfigParser.parseDocument(contents, configPath: "/tmp/config")
        XCTAssertEqual(snapshot.entries.count, 1)
        XCTAssertEqual(snapshot.entries[0].host, "legacy-web")
        XCTAssertEqual(snapshot.entries[0].category, "br52-cp")
    }

    func testWriterCreatesReusesUpdatesAndClearsSCEGroupLinks() throws {
        let workspace = try makeTemporaryWorkspace()
        let configURL = workspace.appendingPathComponent("config")
        let existingGroupID = "369E05A5-CFA5-4015-B86A-BCFD359ECE87"
        try "#SCE_GROUP:\(existingGroupID):::Nome do Grupo\n\n".write(
            to: configURL,
            atomically: true,
            encoding: .utf8
        )

        // Adding a host to an existing category reuses its UUID without duplicating #SCE_GROUP.
        let addExistingGroupRequest = SSHConfigHostSaveRequest(
            host: "ferretto",
            properties: [
                .init(name: "HostName", value: "10.0.0.1"),
                .init(name: "User", value: "ferretto")
            ],
            category: "Nome do Grupo"
        )
        try SSHConfigWriter.apply(.add(addExistingGroupRequest), in: configURL)

        let afterFirstAdd = try String(contentsOf: configURL, encoding: .utf8)
        XCTAssertEqual(
            afterFirstAdd.components(separatedBy: "#SCE_GROUP:").count - 1,
            1
        )
        XCTAssertTrue(afterFirstAdd.contains("    #SCEGroup \(existingGroupID)\n"))

        let firstEntries = try SSHConfigParser.loadEntries(from: workspace.path)
        XCTAssertEqual(firstEntries.count, 1)
        XCTAssertEqual(firstEntries[0].category, "Nome do Grupo")
        XCTAssertEqual(firstEntries[0].categoryGroupID, existingGroupID)

        // Updating to a brand-new category creates a new #SCE_GROUP:<UUID>:::<Name> definition
        // and updates the host's #SCEGroup link.
        let updateRequest = SSHConfigHostSaveRequest(
            host: "ferretto",
            properties: [
                .init(name: "HostName", value: "10.0.0.2"),
                .init(name: "User", value: "ferretto")
            ],
            category: "Production"
        )
        try SSHConfigWriter.apply(.update(entry: firstEntries[0], request: updateRequest), in: configURL)

        let afterUpdate = try String(contentsOf: configURL, encoding: .utf8)
        let updatedSnapshot = SSHConfigParser.parseDocument(afterUpdate, configPath: configURL.path)
        let prodGroup = try XCTUnwrap(updatedSnapshot.categoryGroups.first { $0.name == "Production" })
        XCTAssertFalse(prodGroup.id.isEmpty)
        XCTAssertEqual(updatedSnapshot.entries.first?.category, "Production")
        XCTAssertEqual(updatedSnapshot.entries.first?.categoryGroupID, prodGroup.id)
        XCTAssertTrue(afterUpdate.contains("#SCE_GROUP:\(prodGroup.id):::Production"))
        XCTAssertTrue(afterUpdate.contains("    #SCEGroup \(prodGroup.id)\n"))
        XCTAssertFalse(afterUpdate.contains("#SCEGroup \(existingGroupID)"))

        // Clearing category removes #SCEGroup from the host block.
        let clearCategoryRequest = SSHConfigHostSaveRequest(
            host: "ferretto",
            properties: [
                .init(name: "HostName", value: "10.0.0.2")
            ],
            category: nil
        )
        try SSHConfigWriter.apply(
            .update(entry: updatedSnapshot.entries[0], request: clearCategoryRequest),
            in: configURL
        )

        let afterClear = try String(contentsOf: configURL, encoding: .utf8)
        XCTAssertFalse(afterClear.contains("#SCEGroup "))
        let clearedEntries = try SSHConfigParser.loadEntries(from: workspace.path)
        XCTAssertNil(clearedEntries.first?.category)
    }

    @MainActor
    func testAddAndUpdateConfigHostViaAsyncActionControllerSucceedWithRealStorage() async throws {
        let workspace = try makeTemporaryWorkspace()
        let configURL = workspace.appendingPathComponent("config")
        try "".write(to: configURL, atomically: true, encoding: .utf8)

        let model = makeIsolatedModel(workspacePath: workspace.path)
        try await model.reloadConfigEntries(from: workspace.path)

        let addView = AddSSHConfigHostView(
            configPath: configURL.path,
            identityFileOptions: [],
            availableCategories: model.availableConfigCategories,
            initialCategory: "",
            onSave: { request in
                try await model.addConfigHost(request)
            }
        )

        let controller = AsyncActionController()
        let addDone = expectation(description: "addConfigHost finished")
        var addError: Error?

        controller.run(
            operation: {
                try await addView.onSave(
                    SSHConfigHostSaveRequest(
                        host: "srv-alpha",
                        properties: [
                            .init(name: "HostName", value: "10.0.0.10"),
                            .init(name: "User", value: "deploy")
                        ],
                        category: "Cluster A"
                    )
                )
            },
            onSuccess: { addDone.fulfill() },
            onFailure: { error in
                addError = error
                addDone.fulfill()
            }
        )

        await fulfillment(of: [addDone], timeout: 5)
        XCTAssertNil(addError)
        XCTAssertEqual(model.configEntries.count, 1)
        let added = try XCTUnwrap(model.configEntries.first)
        XCTAssertEqual(added.host, "srv-alpha")
        XCTAssertEqual(added.category, "Cluster A")

        let editView = EditSSHConfigHostView(
            entry: added,
            configPath: configURL.path,
            identityFileOptions: [],
            availableCategories: model.availableConfigCategories,
            onSave: { request in
                try await model.updateConfigHost(added, with: request)
            }
        )

        let editDone = expectation(description: "updateConfigHost finished")
        var editError: Error?

        controller.run(
            operation: {
                try await editView.onSave(
                    SSHConfigHostSaveRequest(
                        host: "srv-alpha-updated",
                        properties: [
                            .init(name: "HostName", value: "10.0.0.11"),
                            .init(name: "User", value: "root")
                        ],
                        category: "Cluster B"
                    )
                )
            },
            onSuccess: { editDone.fulfill() },
            onFailure: { error in
                editError = error
                editDone.fulfill()
            }
        )

        await fulfillment(of: [editDone], timeout: 5)
        XCTAssertNil(editError)
        XCTAssertEqual(model.configEntries.count, 1)
        XCTAssertEqual(model.configEntries.first?.host, "srv-alpha-updated")
        XCTAssertEqual(model.configEntries.first?.category, "Cluster B")
    }

    @MainActor
    func testCreateAndRenameCategoryGroupPreservesUUIDAndRespectsReadOnlyMode() async throws {
        let workspace = try makeTemporaryWorkspace()
        let configURL = workspace.appendingPathComponent("config")
        try "".write(to: configURL, atomically: true, encoding: .utf8)

        let model = makeIsolatedModel(workspacePath: workspace.path)
        try await model.reloadConfigEntries(from: workspace.path)

        // Create a standalone category group with only its name (no host fields required).
        try await model.createConfigCategoryGroup(named: "Staging")
        XCTAssertEqual(model.availableConfigCategories, ["Staging"])
        XCTAssertTrue(model.configEntries.isEmpty)
        let createdGroup = try XCTUnwrap(model.configCategoryGroups.first { $0.name == "Staging" })

        // Add a host linked to the newly created group.
        try await model.addConfigHost(
            SSHConfigHostSaveRequest(
                host: "stg-web",
                properties: [.init(name: "HostName", value: "10.0.1.10")],
                category: "Staging"
            )
        )
        XCTAssertEqual(model.configEntries.first?.categoryGroupID, createdGroup.id)

        // Filter on the group, then rename it: UUID stays identical and filter follows the rename.
        model.selectedConfigCategoryFilter = .category("Staging")
        try await model.renameConfigCategoryGroup(from: "Staging", to: "Homolog")

        XCTAssertEqual(model.availableConfigCategories, ["Homolog"])
        XCTAssertEqual(model.selectedConfigCategoryFilter, .category("Homolog"))
        XCTAssertEqual(model.configEntries.first?.category, "Homolog")
        XCTAssertEqual(model.configEntries.first?.categoryGroupID, createdGroup.id)

        let diskContents = try String(contentsOf: configURL, encoding: .utf8)
        XCTAssertTrue(diskContents.contains("#SCE_GROUP:\(createdGroup.id):::Homolog"))
        XCTAssertTrue(diskContents.contains("    #SCEGroup \(createdGroup.id)"))
        XCTAssertFalse(diskContents.contains(":::Staging"))

        // Read-only mode blocks both creating and renaming groups.
        model.isReadOnlyModeEnabled = true
        do {
            try await model.createConfigCategoryGroup(named: "Blocked")
            XCTFail("Expected read-only error when creating category")
        } catch is ReadOnlyModeRestrictionError {
            // expected
        }

        do {
            try await model.renameConfigCategoryGroup(from: "Homolog", to: "Blocked")
            XCTFail("Expected read-only error when renaming category")
        } catch is ReadOnlyModeRestrictionError {
            // expected
        }
        XCTAssertEqual(model.availableConfigCategories, ["Homolog"])
    }

    func testCategoryGroupingAndFilteringSections() {
        let entries = [
            makeEntry(host: "zeta", category: "work"),
            makeEntry(host: "alpha", category: "br52-cp"),
            makeEntry(host: "plain", category: nil),
            makeEntry(host: "beta", category: "br52-cp")
        ]

        let sections = SSHConfigCategorySection.sections(from: entries)
        XCTAssertEqual(sections.map(\.title), ["br52-cp", "work", "Uncategorized"])
        XCTAssertEqual(sections[0].entries.map(\.host), ["alpha", "beta"])
        XCTAssertEqual(sections[1].entries.map(\.host), ["zeta"])
        XCTAssertEqual(sections[2].entries.map(\.host), ["plain"])

        XCTAssertEqual(
            entries.filter { SSHConfigCategoryFilter.category("br52-cp").matches($0) }.map(\.host),
            ["alpha", "beta"]
        )
        XCTAssertEqual(
            entries.filter { SSHConfigCategoryFilter.uncategorized.matches($0) }.map(\.host),
            ["plain"]
        )
    }

    func testFuzzySearchMatchesCategoryName() {
        let entry = makeEntry(host: "srv01", category: "br52-cp")
        XCTAssertTrue(SSHConfigEntry.fuzzyMatches(query: "br52", in: entry))
        XCTAssertFalse(SSHConfigEntry.fuzzyMatches(query: "nomatch", in: entry))
    }

    // MARK: One-click Duplicate

    func testSuggestedDuplicateHostAvoidsCollisions() {
        XCTAssertEqual(
            SSHConfigEntry.suggestedDuplicateHost(for: "prod", existingHosts: ["prod"]),
            "prod-copy"
        )
        XCTAssertEqual(
            SSHConfigEntry.suggestedDuplicateHost(for: "prod", existingHosts: ["prod", "prod-copy"]),
            "prod-copy-2"
        )
        XCTAssertEqual(
            SSHConfigEntry.suggestedDuplicateHost(
                for: "prod",
                existingHosts: ["prod", "prod-copy", "prod-copy-2"]
            ),
            "prod-copy-3"
        )
    }

    @MainActor
    func testDuplicateConfigHostReusesExistingGroupUUIDAndCopiesProperties() async throws {
        let workspace = try makeTemporaryWorkspace()
        let configURL = workspace.appendingPathComponent("config")
        let groupID = "369E05A5-CFA5-4015-B86A-BCFD359ECE87"
        let initialConfig = """
        #SCE_GROUP:\(groupID):::br52-cp

        Host web-01
            HostName 10.20.30.40
            User admin
            Port 2222
            #SCEGroup \(groupID)
        """
        try initialConfig.write(to: configURL, atomically: true, encoding: .utf8)

        let model = makeIsolatedModel(workspacePath: workspace.path)
        try await model.reloadConfigEntries(from: workspace.path)
        let original = try XCTUnwrap(model.configEntries.first)

        await model.duplicateConfigHost(original)

        XCTAssertEqual(model.configEntries.count, 2)
        let duplicated = try XCTUnwrap(model.configEntries.first { $0.host == "web-01-copy" })
        XCTAssertEqual(duplicated.category, "br52-cp")
        XCTAssertEqual(duplicated.categoryGroupID, groupID)
        XCTAssertEqual(duplicated.hostName, "10.20.30.40")
        XCTAssertEqual(duplicated.user, "admin")
        XCTAssertEqual(model.selectedConfigEntryID, duplicated.id)
        XCTAssertEqual(model.notification?.kind, .success)

        // Should still have only 1 #SCE_GROUP definition for br52-cp.
        let diskText = try String(contentsOf: configURL, encoding: .utf8)
        XCTAssertEqual(diskText.components(separatedBy: "#SCE_GROUP:").count - 1, 1)

        // Second duplicate produces web-01-copy-2 without colliding.
        await model.duplicateConfigHost(original)
        XCTAssertEqual(model.configEntries.count, 3)
        XCTAssertTrue(
            model.configEntries.contains {
                $0.host == "web-01-copy-2"
                    && $0.category == "br52-cp"
                    && $0.categoryGroupID == groupID
            }
        )
    }

    @MainActor
    func testDuplicateConfigHostRespectsReadOnlyModeGate() async throws {
        let workspace = try makeTemporaryWorkspace()
        let configURL = workspace.appendingPathComponent("config")
        let initialConfig = """
        Host protected-host
            HostName 10.0.0.1
        """
        try initialConfig.write(to: configURL, atomically: true, encoding: .utf8)

        let model = makeIsolatedModel(workspacePath: workspace.path)
        model.isReadOnlyModeEnabled = true
        try await model.reloadConfigEntries(from: workspace.path)
        let original = try XCTUnwrap(model.configEntries.first)

        await model.duplicateConfigHost(original)

        let onDiskEntries = try SSHConfigParser.loadEntries(from: workspace.path)
        XCTAssertEqual(onDiskEntries.count, 1)
        XCTAssertEqual(model.notification?.kind, .warning)
    }

    // MARK: Open in Terminal

    func testTerminalCommandBuilderUsesDefaultOrCustomConfigAndEscapesSafely() {
        let simpleEntry = makeEntry(host: "br52-cp", category: nil)
        XCTAssertEqual(
            SSHTerminalCommandBuilder.command(
                for: simpleEntry,
                sshDirectoryPath: SSHWorkspacePath.defaultDirectoryPath
            ),
            "ssh br52-cp"
        )

        XCTAssertEqual(
            SSHTerminalCommandBuilder.command(
                for: simpleEntry,
                sshDirectoryPath: "/tmp/my custom ssh"
            ),
            "ssh -F '/tmp/my custom ssh/config' br52-cp"
        )

        let multiHost = makeEntry(host: "*.prod.internal prod-primary", category: nil)
        XCTAssertEqual(
            SSHTerminalCommandBuilder.connectableHostAlias(for: multiHost),
            "prod-primary"
        )

        let wildcardOnly = makeEntry(host: "*", category: nil)
        XCTAssertNil(SSHTerminalCommandBuilder.command(for: wildcardOnly, sshDirectoryPath: "~/.ssh"))
    }

    @MainActor
    func testOpenConfigHostInTerminalWorksEvenInReadOnlyMode() async throws {
        let workspace = try makeTemporaryWorkspace()
        let launcher = RecordingSSHTerminalLauncher()
        let model = makeIsolatedModel(workspacePath: workspace.path, terminalLauncher: launcher)
        model.isReadOnlyModeEnabled = true

        let entry = makeEntry(host: "br52-cp", category: "work")
        model.openConfigHostInTerminal(entry)

        try await Task.sleep(for: .milliseconds(50))

        let launches = await launcher.recordedLaunches
        XCTAssertEqual(launches.count, 1)
        XCTAssertEqual(launches.first?.host, "br52-cp")
        XCTAssertEqual(launches.first?.directoryPath, workspace.path)
    }

    // MARK: Fixtures

    private func makeTemporaryWorkspace() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ssh-config-enhancements-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        temporaryDirectories.append(url)
        return url
    }

    private func makeEntry(host: String, category: String?) -> SSHConfigEntry {
        SSHConfigEntry(
            id: "test:\(host)",
            host: host,
            lineNumber: 1,
            fields: [
                SSHConfigField(id: "host", name: "Host", value: host, normalizedName: "host"),
                SSHConfigField(id: "hostname", name: "HostName", value: "10.0.0.1", normalizedName: "hostname")
            ],
            sourceFingerprint: "fp-\(host)",
            category: category
        )
    }

    @MainActor
    private func makeIsolatedModel(
        workspacePath: String,
        terminalLauncher: any SSHTerminalLaunching = RecordingSSHTerminalLauncher()
    ) -> AppModel {
        let suiteName = "SSHConfigEnhancementsTests-\(UUID().uuidString)"
        let userDefaults = UserDefaults(suiteName: suiteName)!
        let preferences = AppPreferences(userDefaults: userDefaults)
        preferences.setSSHDirectoryPath(workspacePath)

        return AppModel(
            dependencies: AppModelDependencies(
                keyStorage: EmptySSHKeyStorage(),
                configStorage: SSHConfigStorage(),
                terminalLauncher: terminalLauncher,
                keyActions: SSHKeyFileActions(),
                preferences: preferences,
                workspaceValidator: SSHWorkspaceValidator(fileManager: FileManager.default)
            )
        )
    }
}

private actor RecordingSSHTerminalLauncher: SSHTerminalLaunching {
    struct Launch: Equatable, Sendable {
        let host: String
        let directoryPath: String
    }

    private(set) var recordedLaunches: [Launch] = []

    func openSSHConnection(for entry: SSHConfigEntry, sshDirectoryPath: String) async throws {
        recordedLaunches.append(Launch(host: entry.host, directoryPath: sshDirectoryPath))
    }
}

private actor EmptySSHKeyStorage: SSHKeyStorageManaging {
    func loadKeys(from directoryPath: String) async throws -> SSHKeyInventory {
        SSHKeyInventory(completePairs: [], otherKeys: [])
    }

    func delete(_ key: SSHKeyItem) async throws {}
    func publicKeyContents(for key: SSHKeyItem) async throws -> String { "" }
    func privateKeyContents(for key: SSHKeyItem) async throws -> String { "" }
    func updateComment(for key: SSHKeyItem, comment: String) async throws {}
    func changePassphrase(for key: SSHKeyItem, oldPassphrase: String, newPassphrase: String) async throws {}
    func rename(_ key: SSHKeyItem, to newName: String) async throws -> SSHKeyRenameResult {
        SSHKeyRenameResult(keyID: key.id, pathReplacements: [:])
    }
    func duplicate(_ key: SSHKeyItem, to newName: String) async throws -> SSHKeyItem.ID { key.id }
    func generateKey(_ request: SSHKeyGenerationRequest, in directoryPath: String) async throws -> SSHKeyItem.ID { "" }
    func availableKeyName(for baseName: String, in directoryPath: String) async throws -> String { baseName }
    func existingKeyFileNames(in directoryPath: String) async throws -> Set<String> { [] }
    func subfolderNames(in directoryPath: String) async throws -> [String] { [] }
}
