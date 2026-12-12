import SwiftUI
import Charts
import AppKit

struct MonitorView: View {
    @EnvironmentObject var m: SystemMonitor
    @Local private var procs: [ProcInfo] = []
    let section = AppSection.monitor
    let timer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ResultsHeader(title: "Moniteur", subtitle: "En direct · allumé depuis \(Fmt.duration(m.uptime)) · température : \(thermalText)")
                HStack(spacing: 16) {
                    gauge("CPU", value: m.cpu, text: Fmt.percent(m.cpu), caption: "\(ProcessInfo.processInfo.activeProcessorCount) cœurs", color: Color(hex: 0x5CD2FF))
                    gauge("Mémoire", value: m.memFraction, text: Fmt.percent(m.memFraction),
                          caption: "\(Fmt.memory(m.memUsed)) / \(Fmt.memory(m.memTotal))", color: Color(hex: 0xC678FF))
                    gauge("Disque", value: m.diskUsedFraction, text: Fmt.percent(m.diskUsedFraction),
                          caption: "\(Fmt.bytes(m.diskFree)) libres", color: Color(hex: 0x6EE08A))
                    if m.battery.present {
                        gauge("Batterie", value: m.battery.percent, text: Fmt.percent(m.battery.percent),
                              caption: m.battery.charging ? "En charge" : (m.battery.onAC ? "Sur secteur" : m.battery.timeRemaining.map { "\($0 / 60) h \($0 % 60) min restantes" } ?? "Sur batterie"),
                              color: Color(hex: 0xFFB04A))
                    }
                }
                HStack(spacing: 16) {
                    chart("Charge CPU", data: m.cpuHistory, color: Color(hex: 0x5CD2FF))
                    chart("Mémoire utilisée", data: m.memHistory, color: Color(hex: 0xC678FF))
                }
                HStack(spacing: 16) {
                    stat("arrow.down.circle.fill", "Réception", Fmt.rate(m.netIn))
                    stat("arrow.up.circle.fill", "Envoi", Fmt.rate(m.netOut))
                    stat("memorychip", "Swap utilisé", Fmt.memory(m.swapUsed))
                    if m.battery.present {
                        stat("battery.100", "Santé batterie", m.battery.health.map { Fmt.percent($0) } ?? "—")
                        stat("arrow.triangle.2.circlepath", "Cycles", m.battery.cycles.map(String.init) ?? "—")
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Processus les plus gourmands").font(.system(size: 15, weight: .semibold))
                    ForEach(procs.sorted { $0.cpu > $1.cpu }.prefix(8)) { p in
                        HStack {
                            if let icon = NSRunningApplication(processIdentifier: p.id)?.icon {
                                Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                            } else { Image(systemName: "terminal").frame(width: 18) }
                            Text(p.name).font(.system(size: 12.5))
                            Spacer()
                            Text(String(format: "%.1f %% CPU", p.cpu)).font(.system(size: 12).monospacedDigit()).frame(width: 100, alignment: .trailing)
                            Text(Fmt.bytes(p.memKB * 1024)).font(.system(size: 12).monospacedDigit()).frame(width: 80, alignment: .trailing)
                        }
                    }
                }
                .padding(16).glass(16)
            }
            .padding(22)
        }
        .task { procs = await Task.detached { ProcessLister.list() }.value }
        .onReceive(timer) { _ in Task { procs = await Task.detached { ProcessLister.list() }.value } }
    }

    private var thermalText: String {
        switch m.thermal {
        case .nominal: "normale"
        case .fair: "tiède"
        case .serious: "élevée"
        case .critical: "critique"
        @unknown default: "—"
        }
    }

    private func gauge(_ title: String, value: Double, text: String, caption: String, color: Color) -> some View {
        VStack(spacing: 10) {
            ZStack {
                RingGauge(value: value, accent: color)
                Text(text).font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
            }
            .frame(width: 110, height: 110)
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(caption).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
        }
        .padding(18).frame(maxWidth: .infinity).glass(18)
    }

    private func chart(_ title: String, data: [Double], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold))
            Chart(Array(data.enumerated()), id: \.offset) { i, v in
                AreaMark(x: .value("t", i), y: .value("v", v * 100))
                    .foregroundStyle(LinearGradient(colors: [color.opacity(0.5), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.catmullRom)
                LineMark(x: .value("t", i), y: .value("v", v * 100))
                    .foregroundStyle(color).interpolationMethod(.catmullRom)
            }
            .chartYScale(domain: 0...100)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(values: [0, 50, 100]) { v in
                    AxisGridLine().foregroundStyle(.white.opacity(0.1))
                    AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%").font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)) }
                }
            }
            .frame(height: 140)
        }
        .padding(16).frame(maxWidth: .infinity).glass(16)
    }

    private func stat(_ icon: String, _ title: String, _ value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(section.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                Text(value).font(.system(size: 14, weight: .semibold).monospacedDigit())
            }
            Spacer()
        }
        .padding(12).frame(maxWidth: .infinity).glass(14)
    }
}

struct MenuBarMonitorView: View {
    @EnvironmentObject var m: SystemMonitor
    @EnvironmentObject var activity: ActivityLog
    @Environment(\.openWindow) private var openWindow
    @Local private var busy: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "sparkles")
                Text("MacOptimizer").font(.system(size: 14, weight: .bold, design: .rounded))
                Spacer()
                Text(Fmt.duration(m.uptime)).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            row("cpu", "CPU", m.cpu, Fmt.percent(m.cpu), .cyan)
            row("memorychip", "Mémoire", m.memFraction, "\(Fmt.memory(m.memUsed))", .purple)
            row("internaldrive", "Disque", m.diskUsedFraction, "\(Fmt.bytes(m.diskFree)) libres", .green)
            if m.battery.present {
                row(m.battery.charging ? "battery.100.bolt" : "battery.75", "Batterie", m.battery.percent, Fmt.percent(m.battery.percent), .orange)
            }
            HStack {
                Label(Fmt.rate(m.netIn), systemImage: "arrow.down").font(.system(size: 11).monospacedDigit())
                Spacer()
                Label(Fmt.rate(m.netOut), systemImage: "arrow.up").font(.system(size: 11).monospacedDigit())
            }.foregroundStyle(.secondary)
            Divider()
            HStack(spacing: 8) {
                Button {
                    run("ram") { _ = Maintenance.run(Maintenance.tasks.filter { $0.id == "ram" }) }
                } label: { Label(busy == "ram" ? "…" : "Libérer RAM", systemImage: "memorychip") }
                Button {
                    run("trash") {
                        let items = JunkScanner.children(of: FS.home.appendingPathComponent(".Trash"), minSize: 0)
                        let r = Remover.remove(items, mode: .delete)
                        if items.isEmpty { Shell.osascript("tell application \"Finder\" to empty trash") }
                        Task { @MainActor in ActivityLog.shared.add("Barre des menus", "Corbeille vidée", bytes: r.freed) }
                    }
                } label: { Label(busy == "trash" ? "…" : "Vider corbeille", systemImage: "trash") }
            }
            .buttonStyle(.bordered).controlSize(.small)
            HStack {
                Button("Ouvrir MacOptimizer") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("Quitter") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless).font(.system(size: 12))
        }
        .padding(14)
        .frame(width: 290)
    }

    private func run(_ id: String, _ work: @escaping @Sendable () -> Void) {
        busy = id
        Task {
            await Task.detached { work() }.value
            busy = nil
        }
    }

    private func row(_ icon: String, _ title: String, _ value: Double, _ text: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: icon).frame(width: 16)
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(text).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            }
            ProgressView(value: min(1, max(0, value))).tint(color)
        }
    }
}
