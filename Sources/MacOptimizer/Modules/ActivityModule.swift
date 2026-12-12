import SwiftUI
import Charts

struct ActivityView: View {
    @EnvironmentObject var log: ActivityLog
    @Local private var confirmClear = false
    let section = AppSection.activity

    private var perDay: [(Date, Int64)] {
        let cal = Calendar.current
        let grouped = Dictionary(grouping: log.entries) { cal.startOfDay(for: $0.date) }
        return grouped.map { ($0.key, $0.value.reduce(0) { $0 + $1.bytes }) }
            .sorted { $0.0 < $1.0 }.suffix(30)
    }

    var body: some View {
        VStack(spacing: 16) {
            ResultsHeader(title: "Activité", subtitle: "Historique de tout ce que MacOptimizer a fait pour vous") {
                Button("Effacer l'historique") { confirmClear = true }.buttonStyle(PillButtonStyle()).disabled(log.entries.isEmpty)
            }
            HStack(spacing: 16) {
                summary("Espace libéré au total", Fmt.bytes(log.totalFreed), "externaldrive.fill.badge.checkmark")
                summary("Actions effectuées", "\(log.entries.count)", "checklist")
                summary("Dernière action", log.entries.first.map { Fmt.dateTime($0.date) } ?? "—", "clock.fill")
            }
            if !perDay.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Espace libéré par jour").font(.system(size: 13, weight: .semibold))
                    Chart(perDay, id: \.0) { d in
                        BarMark(x: .value("Jour", d.0, unit: .day), y: .value("Mo", Double(d.1) / 1_000_000))
                            .foregroundStyle(section.accent.gradient)
                            .cornerRadius(4)
                    }
                    .chartYAxis {
                        AxisMarks { v in
                            AxisGridLine().foregroundStyle(.white.opacity(0.1))
                            AxisValueLabel { Text("\(Int(v.as(Double.self) ?? 0)) Mo").font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)) }
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .day)) { _ in
                            AxisValueLabel(format: .dateTime.day().month(.abbreviated)).foregroundStyle(.white.opacity(0.5))
                        }
                    }
                    .frame(height: 150)
                }
                .padding(16).glass(16)
            }
            if log.entries.isEmpty {
                EmptyState(icon: "clock.arrow.circlepath", title: "Aucune activité pour l'instant",
                           detail: "Lancez une analyse intelligente pour commencer.").glass(16)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(log.entries) { e in
                            HStack(spacing: 12) {
                                Image(systemName: icon(for: e.module)).frame(width: 30, height: 30)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(section.accent.opacity(0.35)))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(e.title).font(.system(size: 13, weight: .medium)).lineLimit(2)
                                    Text("\(e.module) · \(Fmt.dateTime(e.date))").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                                }
                                Spacer()
                                if e.bytes > 0 { Text(Fmt.bytes(e.bytes)).font(.system(size: 12, weight: .semibold).monospacedDigit()) }
                            }
                            .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.04)))
                        }
                    }.padding(8)
                }.glass(16)
            }
        }
        .padding(22)
        .alert("Effacer tout l'historique ?", isPresented: $confirmClear) {
            Button("Annuler", role: .cancel) {}
            Button("Effacer", role: .destructive) { log.clear() }
        }
    }

    private func icon(for module: String) -> String {
        AppSection.allCases.first { $0.title == module }?.icon ?? "sparkles"
    }

    private func summary(_ title: String, _ value: String, _ icon: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 22)).foregroundStyle(section.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                Text(value).font(.system(size: 20, weight: .bold, design: .rounded))
            }
            Spacer()
        }
        .padding(16).frame(maxWidth: .infinity).glass(16)
    }
}
