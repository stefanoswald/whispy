import SwiftUI
import AppKit

/// Plain ObservableObject instead of @State: the standalone Command Line
/// Tools lack the SwiftUIMacros plugin the newer SDK's @State macro needs.
final class HistoryViewModel: ObservableObject {
    @Published var query = ""
    @Published var recleaningID: UUID?
}

struct HistoryView: View {
    @EnvironmentObject var historyStore: HistoryStore
    @EnvironmentObject var pipeline: PipelineController
    @EnvironmentObject var settings: SettingsStore

    @StateObject private var model = HistoryViewModel()

    private var results: [HistoryEntry] {
        historyStore.search(model.query)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search dictations…", text: $model.query)
                    .textFieldStyle(.plain)
            }
            .padding(10)
            Divider()

            if !settings.s.historyEnabled {
                banner("History is disabled in Settings > History. New dictations are not being saved.")
            }

            if results.isEmpty {
                Spacer()
                Text(model.query.isEmpty ? "No dictations yet." : "No matches.")
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                List(results) { entry in
                    EntryRow(entry: entry, model: model)
                        .environmentObject(historyStore)
                        .environmentObject(pipeline)
                }
                .listStyle(.inset)
            }
        }
        .frame(minWidth: 560, minHeight: 400)
    }

    private func banner(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.orange)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(Color.orange.opacity(0.1))
    }
}

private struct EntryRow: View {
    let entry: HistoryEntry
    @ObservedObject var model: HistoryViewModel
    @EnvironmentObject var historyStore: HistoryStore
    @EnvironmentObject var pipeline: PipelineController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(entry.date, style: .date)
                Text(entry.date, style: .time)
                Text("·")
                Text(entry.mode.displayName)
                if let app = entry.appName {
                    Text("·")
                    Text(app)
                }
                Spacer()
                if model.recleaningID == entry.id {
                    ProgressView().controlSize(.small)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Text(entry.cleanedText)
                .lineLimit(4)
                .textSelection(.enabled)

            HStack(spacing: 12) {
                Button("Copy") {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(entry.cleanedText, forType: .string)
                }
                Button("Re-insert") {
                    pipeline.reinsertFromHistory(entry.cleanedText)
                }
                Menu("Re-run cleanup") {
                    ForEach(WritingMode.allCases) { mode in
                        Button(mode.displayName) { reclean(as: mode) }
                    }
                }
                .frame(width: 130)
                Spacer()
                Button(role: .destructive) {
                    historyStore.delete(entry)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }

    private func reclean(as mode: WritingMode) {
        model.recleaningID = entry.id
        Task {
            let newText = await pipeline.reclean(entry: entry, as: mode)
            await MainActor.run {
                model.recleaningID = nil
                let newEntry = HistoryEntry(rawText: entry.rawText, cleanedText: newText,
                                            mode: mode, appName: entry.appName)
                historyStore.add(newEntry, limit: pipeline.settings.s.historyLimit)
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(newText, forType: .string)
            }
        }
    }
}
