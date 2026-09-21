import Foundation
import MurmurCore
import Testing
@testable import Vault

private func withStore(_ body: (TemplateStore, URL) async throws -> Void) async throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("murmur-templates-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try await body(TemplateStore(root: root), root)
}

// MARK: - The file format

@Test func aTemplateSurvivesTheRoundTrip() {
    let template = NoteTemplate(
        name: "Discovery call",
        titleHints: ["discovery", "intro call"],
        body: "## Who they are\n-\n\n## Budget\n-")
    let parsed = TemplateStore.parse(TemplateStore.markdown(for: template))
    #expect(parsed?.name == "Discovery call")
    #expect(parsed?.titleHints == ["discovery", "intro call"])
    // The body is Markdown full of its own headings. They are content, not structure.
    #expect(parsed?.body == "## Who they are\n-\n\n## Budget\n-")
    #expect(parsed?.id == template.id)
}

@Test func aTemplateWithNoHintsWritesNoHintsLine() {
    let markdown = TemplateStore.markdown(for: NoteTemplate(name: "Blank", body: ""))
    #expect(!markdown.contains("hints:"))
    #expect(TemplateStore.parse(markdown)?.name == "Blank")
}

@Test func aTemplateWrittenByHandWithNoIdStillLoads() {
    // Someone drops a file into the folder in Obsidian. It should simply work.
    let markdown = """
        ---
        type: template
        name: Standup
        ---

        ## Yesterday
        -
        """
    let parsed = TemplateStore.parse(markdown)
    #expect(parsed?.name == "Standup")
    #expect(parsed?.body == "## Yesterday\n-")
}

@Test func somethingThatIsNotATemplateIsRefused() {
    #expect(TemplateStore.parse("") == nil)
    #expect(TemplateStore.parse("just some prose") == nil)
    // Front matter without a name names nothing.
    #expect(TemplateStore.parse("---\ntype: template\n---\n\nbody") == nil)
}

// MARK: - On disk

@Test func savedTemplatesComeBackInNameOrder() async throws {
    try await withStore { store, _ in
        try await store.save(NoteTemplate(name: "Retro", body: "b"))
        try await store.save(NoteTemplate(name: "Discovery call", body: "a"))
        #expect(await store.list().map(\.name) == ["Discovery call", "Retro"])
    }
}

@Test func renamingATemplateDoesNotLeaveTheOldOneBehind() async throws {
    // The filename comes from the name, so a rename writes a new file. The old one has
    // to go, or the template shows up twice under both names.
    try await withStore { store, _ in
        var template = NoteTemplate(name: "Discovery", body: "a")
        try await store.save(template)
        template.name = "Discovery call"
        try await store.save(template)
        #expect(await store.list().map(\.name) == ["Discovery call"])
    }
}

@Test func editingATemplateKeepsOneCopy() async throws {
    try await withStore { store, _ in
        var template = NoteTemplate(name: "Retro", body: "first")
        try await store.save(template)
        template.body = "second"
        try await store.save(template)
        let listed = await store.list()
        #expect(listed.count == 1)
        #expect(listed.first?.body == "second")
    }
}

@Test func aDeletedTemplateIsGone() async throws {
    try await withStore { store, _ in
        let template = NoteTemplate(name: "Retro", body: "a")
        try await store.save(template)
        try await store.delete(template)
        #expect(await store.list().isEmpty)
    }
}

// MARK: - Seeding

@Test func anEmptyVaultIsGivenAStartingSet() async throws {
    try await withStore { store, _ in
        let seeded = try await store.seedIfMissing(with: NoteTemplate.defaults)
        #expect(seeded == true)
        #expect(await store.list().count == NoteTemplate.defaults.count)
    }
}

@Test func seedingHappensOnceAndNeverArguesWithTheUser() async throws {
    // A user who deleted every template meant to. Putting them back on the next launch
    // would be the app overruling them, so the folder existing is what marks it done.
    try await withStore { store, _ in
        try await store.seedIfMissing(with: NoteTemplate.defaults)
        for template in await store.list() { try await store.delete(template) }

        let seededAgain = try await store.seedIfMissing(with: NoteTemplate.defaults)
        #expect(seededAgain == false)
        #expect(await store.list().isEmpty)
    }
}

@Test func seedingCarriesTheUsersOwnTemplatesRatherThanTheDefaults() async throws {
    // The migration case: whatever was in settings.json is what lands in the vault.
    try await withStore { store, _ in
        let mine = [NoteTemplate(name: "My shape", titleHints: ["mine"], body: "## Mine\n-")]
        try await store.seedIfMissing(with: mine)
        let listed = await store.list()
        #expect(listed.map(\.name) == ["My shape"])
        #expect(listed.first?.titleHints == ["mine"])
        #expect(listed.first?.body == "## Mine\n-")
    }
}
