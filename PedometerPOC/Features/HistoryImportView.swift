import SwiftUI
import UniformTypeIdentifiers

struct HistoryImportView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var showFile = false
    @State private var rows: [HistoryImportRow] = []
    @State private var owner = ""
    @State private var source = ""
    @State private var session = UUID()
    @State private var status: String?
    @State private var error: String?
    @State private var busy = false
    var body: some View {
        NavigationStack {
            Form {
                Section("Recent days from this iPhone") {
                    Text("Recover the recent days still available from your phone—usually about a week. Saved days are updated without adding the same steps twice.")
                    Button("Recover phone history") {
                        busy = true; error = nil
                        Task {
                            await model.enableMotion()
                            status = model.sensorError == nil && model.motionState == .authorized ? "Recent phone history refreshed." : nil
                            error = model.sensorError ?? (model.motionState == .authorized ? nil : model.motionState.message)
                            busy = false
                        }
                    }.disabled(busy || model.isRefreshing || model.motionState == .unsupported)
                }.listRowBackground(StepStyle.surface)
                Section("Older history from a file") {
                    Text("Choose a CSV with date and steps columns. Optional timezone must match your home time zone. Dates use YYYY-MM-DD. Example: 2025-01-15,12500")
                    Text("Days use \(TimeZonePresentation.name(model.settings.timezone)). Your home time zone stays fixed after importing.").font(.caption)
                    Text("Imports stay on this phone and never enter group rankings. Existing days are kept. Recent days must come from Core Motion.").font(.caption)
                    Button("Choose CSV file") { showFile = true }.disabled(busy)
                    if !rows.isEmpty {
                        Text("\(rows.count) daily totals · \(rows.first!.id) to \(rows.last!.id)")
                        Button("Import \(rows.count) days") {
                            do {
                                guard owner == model.owner, source == model.source, session == model.session else {
                                    throw SensorFailure(message: "Your account changed. Choose the file again.")
                                }
                                let count = try HistoryImporter.apply(rows, repository: model.repository, owner: owner, source: source, now: Date())
                                status = "Imported \(count) days. Kept \(rows.count - count) existing days."
                                rows = []; model.reload(); error = nil
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                }.listRowBackground(StepStyle.surface)
                if busy { ProgressView() }
                if let status { Text(status).foregroundStyle(StepStyle.green) }
                if let error { Text(error).foregroundStyle(StepStyle.orange) }
            }.navigationTitle("Import history").stepSurface()
                .toolbar { Button("Done") { dismiss() } }
                .fileImporter(isPresented: $showFile, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
                    do {
                        let url = try result.get()
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 2 * 1024 * 1024 else {
                            throw SensorFailure(message: "Choose a CSV smaller than 2 MB.")
                        }
                        let parsed = try HistoryCSV.parse(Data(contentsOf: url), timezone: model.settings.timezone, now: Date())
                        owner = model.owner; source = model.source; session = model.session
                        rows = parsed; error = nil; status = nil
                    } catch { rows = []; self.error = error.localizedDescription }
                }
        }
    }
}
