//
//  RunScriptIntent.swift
//  SideStore
//

#if os(iOS)
import AppIntents

@available(iOS 17.0, *)
struct ScriptEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "SideStore Script"
    static var defaultQuery = ScriptEntityQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

@available(iOS 17.0, *)
struct ScriptEntityQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [ScriptEntity] {
        ScriptStore.shared.scripts
            .filter { identifiers.contains($0.id.uuidString) }
            .map { ScriptEntity(id: $0.id.uuidString, name: $0.name) }
    }

    @MainActor
    func suggestedEntities() async throws -> [ScriptEntity] {
        ScriptStore.shared.scripts
            .filter { $0.enabled && $0.triggers.contains(.shortcut) }
            .map { ScriptEntity(id: $0.id.uuidString, name: $0.name) }
    }
}

@available(iOS 17.0, *)
struct RunScriptIntent: AppIntent {
    static var title: LocalizedStringResource = "Run SideStore Script"
    static var description = IntentDescription("Runs one of your SideStore scripts. Turn on “From Shortcuts” in the script first.")
    static var openAppWhenRun = false

    @Parameter(title: "Script")
    var script: ScriptEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Run \(\.$script)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let stored = ScriptStore.shared.scripts.first(where: { $0.id.uuidString == script.id }) else {
            throw IntentError(ScriptError.notFound(script.name))
        }
        guard stored.enabled, stored.triggers.contains(.shortcut) else {
            return .result(dialog: "Turn on “From Shortcuts” for \(stored.name) in SideStore first.")
        }
        let result: Result<Void, Error> = await withCheckedContinuation { continuation in
            let started = ScriptStore.shared.run(stored, trigger: .shortcut) { continuation.resume(returning: $0) }
            if !started { continuation.resume(returning: .failure(ScriptError.badArgument("\(stored.name) is already running."))) }
        }
        switch result {
        case .success: return .result(dialog: "\(stored.name) finished.")
        case .failure(let error): throw IntentError(error)
        }
    }
}
#endif
