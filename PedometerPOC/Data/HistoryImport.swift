import Foundation
import SwiftData

struct HistoryImportRow: Identifiable {
    var id: String { interval.label }
    let interval: DayInterval
    let steps: Int
}

enum HistoryCSV {
    static func parse(_ data: Data, timezone: String, now: Date) throws -> [HistoryImportRow] {
        guard data.count <= 2 * 1024 * 1024, let text = String(data: data, encoding: .utf8) else {
            throw SensorFailure(message: "Choose a UTF-8 CSV smaller than 2 MB.")
        }
        let records = try records(text.replacingOccurrences(of: "\u{FEFF}", with: ""))
        guard let header = records.first, records.count > 1, records.count <= 10001 else {
            throw SensorFailure(message: "Include a header and 1–10,000 daily rows.")
        }
        let names = header.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard Set(names).count == names.count, let dateColumn = names.firstIndex(of: "date"), let stepColumn = names.firstIndex(of: "steps") else {
            throw SensorFailure(message: "The CSV needs unique date and steps columns. Dates use YYYY-MM-DD.")
        }
        let zoneColumn = names.firstIndex(of: "timezone")
        let boundary = DayBoundaryService(timezone: timezone)
        let cutoff = boundary.retrievableDays(now: now).map(\.start).min()!
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = boundary.calendar; format.timeZone = boundary.calendar.timeZone
        format.dateFormat = "yyyy-MM-dd"; format.isLenient = false
        var rows: [String: HistoryImportRow] = [:]
        for (index, values) in records.dropFirst().enumerated() {
            guard values.count == names.count else { throw SensorFailure(message: "Row \(index + 2) has the wrong number of columns.") }
            let label = values[dateColumn].trimmingCharacters(in: .whitespaces)
            let amount = values[stepColumn].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
            guard label.count == 10, let date = format.date(from: label), format.string(from: date) == label,
                  !amount.isEmpty, amount.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let steps = Int(amount), (0...300000).contains(steps) else {
                throw SensorFailure(message: "Row \(index + 2) needs a valid YYYY-MM-DD date and 0–300,000 whole steps.")
            }
            if let zoneColumn, !values[zoneColumn].isEmpty, values[zoneColumn] != timezone {
                throw SensorFailure(message: "Row \(index + 2) uses a different time zone. Import days in \(timezone).")
            }
            let interval = boundary.day(containing: date)
            guard interval.end <= cutoff else { throw SensorFailure(message: "\(label) is recent. Recover recent days from this iPhone; CSV import is for older history.") }
            if let prior = rows[label], prior.steps != steps { throw SensorFailure(message: "Conflicting totals for \(label). Keep one total per date.") }
            rows[label] = HistoryImportRow(interval: interval, steps: steps)
        }
        return rows.values.sorted { $0.interval.start < $1.interval.start }
    }

    private static func records(_ text: String) throws -> [[String]] {
        let chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        var result: [[String]] = [], row: [String] = [], field = ""
        var quoted = false, closed = false, index = 0
        while index < chars.count {
            let char = chars[index]
            if char == "\"" {
                if quoted {
                    if index + 1 < chars.count && chars[index + 1] == "\"" { field.append("\""); index += 1 }
                    else { quoted = false; closed = true }
                } else if field.isEmpty && !closed { quoted = true }
                else { throw SensorFailure(message: "Malformed CSV quotation.") }
            } else if !quoted && (char == "," || char == "\n") {
                row.append(field); field = ""; closed = false
                if char == "\n" {
                    if row.contains(where: { !$0.isEmpty }) { result.append(row) }
                    row = []
                }
            } else {
                if closed && !char.isWhitespace { throw SensorFailure(message: "Malformed CSV after a quoted value.") }
                if !closed { field.append(char) }
            }
            index += 1
        }
        guard !quoted else { throw SensorFailure(message: "Unclosed quotation in CSV.") }
        row.append(field)
        if row.contains(where: { !$0.isEmpty }) { result.append(row) }
        return result
    }
}

@MainActor enum HistoryImporter {
    static func apply(_ rows: [HistoryImportRow], repository: StepRepository, owner: String, source: String, now: Date) throws -> Int {
        var count = 0
        do {
            let settings = try repository.settings(owner: owner)
            guard rows.allSatisfy({ $0.interval.timezone == settings.timezone }) else {
                throw SensorFailure(message: "Your home time zone changed. Choose the file again.")
            }
            for row in rows {
                guard try repository.find(owner: owner, source: source, interval: row.interval) == nil else { continue }
                let day = StepDaySnapshot(owner: owner, source: source, interval: row.interval,
                    reading: Measurement(steps: row.steps, measuredThrough: row.interval.end, queriedAt: now), synthetic: false)
                day.importedAt = now; day.coverage = "imported"
                repository.context.insert(day); count += 1
            }
            if count > 0 && settings.startedAt == nil { settings.startedAt = now }
            try repository.context.save()
            return count
        } catch { repository.context.rollback(); throw error }
    }
}
