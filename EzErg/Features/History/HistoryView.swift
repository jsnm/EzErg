import Charts
import SwiftData
import SwiftUI

struct HistoryView: View {
  @Environment(\.modelContext) private var modelContext
  @State private var sessions: [WorkoutSession] = []
  @State private var recentSessions: [WorkoutSession] = []
  @State private var fetchOffset = 0
  @State private var canLoadMore = true
  @State private var loadedTotal: Int?
  @State private var errorMessage: String?
  private let pageSize = 50

  var body: some View {
    NavigationStack {
      List {
        if let errorMessage {
          Section { Text(errorMessage); Button("Retry") { reload() } }
        } else if sessions.isEmpty {
          Text("No workouts yet").foregroundStyle(.secondary)
        } else {
          Section("Trends (30 days)") { TrendChartsView(sessions: recentSessions).listRowInsets(EdgeInsets()) }
          Section("Workouts") {
            ForEach(sessions) { session in
              NavigationLink { WorkoutDetailView(session: session) } label: {
                VStack(alignment: .leading, spacing: 4) {
                  Text(session.name).font(.headline)
                  Text(session.startedAt.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                  HStack(spacing: 8) {
                    Text("\(session.status == .completed ? "Completed" : "Stopped") · \(formatDuration(session.durationSeconds))")
                    Text("Avg \(session.summary?.avgPower ?? 0)W")
                    if let avgHr = session.summary?.avgHr { Text("HR \(avgHr)bpm") }
                  }
                  .font(.caption).foregroundStyle(.secondary)
                }
              }
            }
            if canLoadMore { Button("Load More") { loadPage() } }
          }
        }
      }
      .navigationTitle("History")
      .task { reloadIfChanged() }
    }
  }

  /// Runs each time the tab appears; keeps loaded pages and scroll position unless sessions were added or removed.
  private func reloadIfChanged() {
    let total = try? modelContext.fetchCount(FetchDescriptor<WorkoutSession>())
    if sessions.isEmpty || total != loadedTotal { reload() }
    loadedTotal = total
  }

  private func reload() {
    sessions = []; fetchOffset = 0; canLoadMore = true; errorMessage = nil
    do {
      let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
      var trend = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.startedAt >= cutoff }, sortBy: [SortDescriptor(\.startedAt)])
      trend.relationshipKeyPathsForPrefetching = [\.summary]
      recentSessions = try modelContext.fetch(trend)
      loadPage()
    } catch { errorMessage = error.localizedDescription }
  }

  private func loadPage() {
    do {
      var descriptor = FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
      descriptor.fetchLimit = pageSize
      descriptor.fetchOffset = fetchOffset
      descriptor.relationshipKeyPathsForPrefetching = [\.summary]
      let page = try modelContext.fetch(descriptor)
      sessions.append(contentsOf: page)
      fetchOffset += page.count
      canLoadMore = page.count == pageSize
    } catch { errorMessage = error.localizedDescription }
  }

  private func formatDuration(_ seconds: Int) -> String { Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)) }
}

private struct TrendChartsView: View {
  let sessions: [WorkoutSession]
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if sessions.isEmpty { Text("No recent workouts").foregroundStyle(.secondary) }
      else {
        Chart(sessions) { session in
          if let summary = session.summary { LineMark(x: .value("Date", session.startedAt), y: .value("Avg Power", summary.avgPower)).foregroundStyle(.blue) }
        }.frame(height: 140)
        Chart(sessions) { session in
          if let value = session.summary?.avgHr { LineMark(x: .value("Date", session.startedAt), y: .value("Avg HR", value)).foregroundStyle(.red) }
        }.frame(height: 140)
      }
    }.padding(.vertical, 8)
  }
}

private struct WorkoutDetailView: View {
  let session: WorkoutSession
  private struct Point: Identifiable { let id: UUID; let second: Int; let target: Int; let actual: Int? }
  private var points: [Point] {
    let sorted = session.samples.sorted(by: { $0.timestamp < $1.timestamp })
    let hasActiveAxis = sorted.contains { $0.activeElapsedSeconds > 0 }
    return sorted.enumerated().map {
      Point(id: $0.element.id, second: hasActiveAxis ? $0.element.activeElapsedSeconds : $0.offset, target: $0.element.targetWatts, actual: $0.element.isPowerAvailable ? $0.element.actualWatts : nil)
    }
  }
  private var decodedTargets: [Double] { session.targets }

  var body: some View {
    let chartPoints = points
    let targets = decodedTargets
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        if !chartPoints.isEmpty {
          Chart(chartPoints) { point in
            if let actual = point.actual { LineMark(x: .value("Active time", point.second), y: .value("Watts", actual), series: .value("Series", "Actual")).foregroundStyle(.blue) }
            LineMark(x: .value("Active time", point.second), y: .value("Watts", point.target), series: .value("Series", "Target")).foregroundStyle(.gray)
          }.frame(height: 200)
        }
        if let summary = session.summary {
          VStack(alignment: .leading, spacing: 6) {
            Text("Summary").font(.headline)
            Text("Status: \(session.status == .completed ? "Completed" : "Stopped")")
            Text("Active duration: \(Duration.seconds(session.durationSeconds).formatted(.time(pattern: .minuteSecond)))")
            if let planned = session.plannedDurationSeconds { Text("Planned duration: \(Duration.seconds(planned).formatted(.time(pattern: .minuteSecond)))") }
            Text("Avg power: \(summary.avgPower)W")
            Text("Max power: \(summary.maxPower)W")
            if let avg = summary.avgHr { Text("Avg HR: \(avg)bpm") }
            if let max = summary.maxHr { Text("Max HR: \(max)bpm") }
            Text(String(format: "Compliance: %.0f%%", summary.compliancePercent))
          }
        }
        VStack(alignment: .leading, spacing: 6) {
          Text("Intervals").font(.headline)
          ForEach(targets.indices, id: \.self) { index in Text("Block \(index + 1): \(displayTarget(targets[index]))").font(.caption).foregroundStyle(.secondary) }
        }
      }.padding()
    }.navigationTitle(session.name)
  }

  private func displayTarget(_ value: Double) -> String { session.targetMode == .percentFtp ? "\(Int(value * 100))%" : "\(Int(value))W" }
}
