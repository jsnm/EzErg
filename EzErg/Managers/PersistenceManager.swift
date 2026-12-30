import Foundation
import SwiftData

@MainActor
final class PersistenceManager {
  nonisolated deinit {} // See BUILD_SPEC.md, "Class deinitializers".

  private let context: ModelContext
  private let commit: () throws -> Void
  private let fetchTemplatesOverride: (() throws -> [WorkoutTemplate])?
  private let fetchSessionsOverride: (() throws -> [WorkoutSession])?
  private let fetchSettingsOverride: (() throws -> AppSettings?)?

  init(
    context: ModelContext,
    commit: (() throws -> Void)? = nil,
    fetchTemplates: (() throws -> [WorkoutTemplate])? = nil,
    fetchSessions: (() throws -> [WorkoutSession])? = nil,
    fetchSettings: (() throws -> AppSettings?)? = nil
  ) {
    self.context = context
    self.commit = commit ?? { try context.save() }
    fetchTemplatesOverride = fetchTemplates
    fetchSessionsOverride = fetchSessions
    fetchSettingsOverride = fetchSettings
  }

  func fetchTemplates() throws -> [WorkoutTemplate] {
    if let fetchTemplatesOverride { return try fetchTemplatesOverride() }
    let descriptor = FetchDescriptor<WorkoutTemplate>(sortBy: [SortDescriptor(\.createdAt, order: .forward)])
    return try context.fetch(descriptor)
  }

  func fetchSessions(limit: Int? = nil) throws -> [WorkoutSession] {
    if let fetchSessionsOverride { return try fetchSessionsOverride() }
    var descriptor = FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
    if let limit {
      descriptor.fetchLimit = limit
    }
    return try context.fetch(descriptor)
  }

  func fetchSettings() throws -> AppSettings? {
    if let fetchSettingsOverride { return try fetchSettingsOverride() }
    let descriptor = FetchDescriptor<AppSettings>()
    return try context.fetch(descriptor).first
  }

  func saveTemplate(_ template: WorkoutTemplate) throws {
    if template.modelContext == nil { context.insert(template) }
    try saveContext()
  }

  func saveSession(_ session: WorkoutSession) throws {
    context.insert(session)
    try saveContext()
  }

  /// Saves a recovered ride once, even if an earlier attempt saved it or left it pending. Returns whether it was new.
  func saveSessionIfMissing(id: UUID, makeSession: () -> WorkoutSession) throws -> Bool {
    let isMissing = try context.fetchCount(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })) == 0
    if isMissing { context.insert(makeSession()) }
    try saveContext()
    return isMissing
  }

  func deleteTemplate(_ template: WorkoutTemplate) throws {
    context.delete(template)
    try saveContext()
  }

  func deleteSession(_ session: WorkoutSession) throws {
    context.delete(session)
    try saveContext()
  }

  func ensureSettings() throws -> AppSettings {
    if let settings = try fetchSettings() {
      try saveContext()
      return settings
    }

    let settings = AppSettings()
    context.insert(settings)
    try saveContext()
    return settings
  }

  func seedTemplatesIfNeeded() throws {
    let existing = try fetchTemplates()
    let presets: [(UUID, String, Int, [Double])] = [
      (UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, "20 min steady", 20, repeatingTargets(value: 0.75, durationSeconds: 20 * 60)),
      (UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, "4x4", 40, fourByFourTargets()),
      (UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, "30/30s", 20, thirtyThirtyTargets()),
      (UUID(uuidString: "00000000-0000-0000-0000-000000000004")!, "Recovery Spin", 30, repeatingTargets(value: 0.55, durationSeconds: 30 * 60)),
      (UUID(uuidString: "00000000-0000-0000-0000-000000000005")!, "Tempo 30", 30, repeatingTargets(value: 0.85, durationSeconds: 30 * 60)),
      (UUID(uuidString: "00000000-0000-0000-0000-000000000006")!, "Threshold 3x8", 44, threeByEightTargets())
    ]
    for preset in presets {
      if let match = existing.first(where: { $0.id == preset.0 || $0.name == preset.1 }) {
        match.isBuiltIn = true
      } else {
        context.insert(WorkoutTemplate(id: preset.0, name: preset.1, durationSeconds: preset.2 * 60, targetMode: .percentFtp, targets: preset.3, isBuiltIn: true))
      }
    }
    try saveContext()
  }

  private func saveContext() throws {
    try commit()
  }

  private func repeatingTargets(value: Double, durationSeconds: Int, blockSizeSeconds: Int = 30) -> [Double] {
    let blockCount = max(1, durationSeconds / blockSizeSeconds)
    return Array(repeating: value, count: blockCount)
  }

  private func fourByFourTargets() -> [Double] {
    let warmup = repeatingTargets(value: 0.6, durationSeconds: 8 * 60)
    let interval = repeatingTargets(value: 1.05, durationSeconds: 4 * 60)
    let recovery = repeatingTargets(value: 0.6, durationSeconds: 3 * 60)
    let cooldown = repeatingTargets(value: 0.55, durationSeconds: 7 * 60)
    return warmup + interval + recovery + interval + recovery + interval + recovery + interval + cooldown
  }

  private func thirtyThirtyTargets() -> [Double] {
    let warmup = repeatingTargets(value: 0.6, durationSeconds: 4 * 60)
    let work = repeatingTargets(value: 1.1, durationSeconds: 30)
    let rest = repeatingTargets(value: 0.55, durationSeconds: 30)
    let repeats = Array(repeating: work + rest, count: 10).flatMap { $0 }
    let cooldown = repeatingTargets(value: 0.6, durationSeconds: 6 * 60)
    return warmup + repeats + cooldown
  }

  private func threeByEightTargets() -> [Double] {
    let warmup = repeatingTargets(value: 0.6, durationSeconds: 6 * 60)
    let work = repeatingTargets(value: 1.0, durationSeconds: 8 * 60)
    let rest = repeatingTargets(value: 0.55, durationSeconds: 3 * 60)
    let cooldown = repeatingTargets(value: 0.55, durationSeconds: 8 * 60)
    return warmup + work + rest + work + rest + work + cooldown
  }
}
