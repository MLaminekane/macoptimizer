import SwiftUI

struct RootView: View {
    @Local private var section: AppSection = .smart

    @StateObject private var smart = SmartCareVM()
    @StateObject private var cleanup = CleanupVM()
    @StateObject private var protection = ProtectionVM()
    @StateObject private var performance = PerformanceVM()
    @StateObject private var apps = ApplicationsVM()
    @StateObject private var clutter = ClutterVM()
    @StateObject private var space = SpaceLensVM()
    @StateObject private var dev = DevVM()

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(selection: $section)
                .frame(width: 232)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, 14)
                .id(section)
                .transition(.opacity)
        }
        .background(AppBackground(section: section).ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.25), value: section)
    }

    @ViewBuilder private var content: some View {
        switch section {
        case .smart: SmartCareView(vm: smart, cleanupVM: cleanup) { section = $0 }
        case .cleanup: CleanupView(vm: cleanup)
        case .protection: ProtectionView(vm: protection)
        case .performance: PerformanceView(vm: performance)
        case .applications: ApplicationsView(vm: apps)
        case .clutter: ClutterView(vm: clutter)
        case .space: SpaceLensView(vm: space)
        case .devtools: DevView(vm: dev)
        case .monitor: MonitorView()
        case .activity: ActivityView()
        }
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @Binding var selection: AppSection
    @EnvironmentObject var monitor: SystemMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Brand
            HStack(spacing: 11) {
                AppLogo(size: 34)
                    .shadow(color: Color(hex: 0x7B6CFF).opacity(0.45), radius: 10, y: 3)
                VStack(alignment: .leading, spacing: 1) {
                    Text("MacOptimizer").font(.system(size: 15, weight: .semibold, design: .rounded))
                    Text("Entretien du Mac").font(.system(size: 11)).foregroundStyle(Palette.textTertiary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 46)
            .padding(.bottom, 26)

            header("Entretien")
            VStack(spacing: 2) {
                ForEach(AppSection.main) { s in
                    SidebarRow(section: s, selected: selection == s) { selection = s }
                }
            }

            header("Outils").padding(.top, 20)
            VStack(spacing: 2) {
                ForEach(AppSection.secondary) { s in
                    SidebarRow(section: s, selected: selection == s) { selection = s }
                }
            }

            Spacer(minLength: 16)
            StorageCard(monitor: monitor, selection: $selection)
                .padding(.bottom, 16)
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
        .background(
            ZStack {
                VisualEffect(material: .sidebar)
                Palette.base.opacity(0.55)
            }
            .ignoresSafeArea()
        )
        .overlay(alignment: .trailing) {
            Rectangle().fill(Palette.stroke).frame(width: 1).ignoresSafeArea()
        }
    }

    private func header(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(1.1)
            .foregroundStyle(Palette.textTertiary)
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
    }
}

struct SidebarRow: View {
    let section: AppSection
    let selected: Bool
    let action: () -> Void
    @Local private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: section.icon)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(selected ? AnyShapeStyle(section.vivid) : AnyShapeStyle(Color.white.opacity(hovering ? 0.85 : 0.55)))
                    .frame(width: 20)
                Text(section.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .white : .white.opacity(hovering ? 0.9 : 0.68))
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Color.white.opacity(0.085) : (hovering ? Color.white.opacity(0.04) : .clear))
            )
            .overlay(alignment: .leading) {
                if selected {
                    Capsule().fill(section.vivid)
                        .frame(width: 3, height: 16)
                        .shadow(color: section.accent.opacity(0.8), radius: 4)
                        .offset(x: -6)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .animation(.easeOut(duration: 0.2), value: selected)
    }
}

struct StorageCard: View {
    @ObservedObject var monitor: SystemMonitor
    @Binding var selection: AppSection
    @Local private var hoverDisk = false
    @Local private var hoverMem = false
    @Local private var showMemory = false

    private static let red = Color(hex: 0xFF6B6B)
    private static let orange = Color(hex: 0xFFB35E)
    private static let green = Color(hex: 0x4ADE9B)

    private var diskColor: Color? {
        monitor.diskFreeFraction < 0.05 || monitor.diskFree < 10_000_000_000 ? Self.red
            : monitor.diskFreeFraction < 0.15 ? Self.orange : nil
    }

    private var pressureColor: Color {
        switch monitor.memPressure {
        case .normal: Self.green
        case .warning: Self.orange
        case .critical: Self.red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            disk
            Rectangle().fill(Palette.stroke).frame(height: 1).padding(.horizontal, 10)
            memory
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.stroke, lineWidth: 1))
    }

    // MARK: Disk

    private var disk: some View {
        Button { selection = .space } label: {
            HStack(spacing: 11) {
                ZStack {
                    Circle().stroke(.white.opacity(0.08), lineWidth: 4)
                    Circle().trim(from: 0, to: max(0.01, monitor.diskUsedFraction))
                        .stroke(diskColor.map { AnyShapeStyle($0) }
                                ?? AnyShapeStyle(LinearGradient(colors: Palette.brand, startPoint: .topLeading, endPoint: .bottomTrailing)),
                                style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int((monitor.diskUsedFraction * 100).rounded()))")
                        .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Palette.textSecondary)
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(monitor.volumeName).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        if let c = diskColor {
                            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9)).foregroundStyle(c)
                        }
                    }
                    Text("\(Fmt.bytes(monitor.diskFree)) libres")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(diskColor ?? Palette.textSecondary)
                    Text("sur \(Fmt.bytes(monitor.diskTotal))")
                        .font(.system(size: 10).monospacedDigit()).foregroundStyle(Palette.textTertiary)
                    if monitor.diskPurgeable > 1_000_000_000 {
                        Text("+ \(Fmt.bytes(monitor.diskPurgeable)) purgeables")
                            .font(.system(size: 10).monospacedDigit()).foregroundStyle(Palette.textTertiary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Palette.textTertiary).opacity(hoverDisk ? 1 : 0)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(hoverDisk ? 0.05 : 0)).padding(2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hoverDisk = h } }
        .help("\(Int((monitor.diskUsedFraction * 100).rounded())) % utilisés. "
              + (monitor.diskPurgeable > 0 ? "L'espace purgeable (caches, snapshots locaux) est libéré par macOS à la demande. " : "")
              + "Cliquez pour voir ce qui occupe le disque.")
    }

    // MARK: Memory

    private var memory: some View {
        Button { showMemory.toggle() } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("Mémoire").font(.system(size: 10.5)).foregroundStyle(Palette.textSecondary)
                    HStack(spacing: 3) {
                        Circle().fill(pressureColor).frame(width: 5, height: 5)
                        Text(monitor.memPressure.label).font(.system(size: 10, weight: .semibold)).foregroundStyle(pressureColor)
                    }
                    Spacer()
                    Text("\(Fmt.memory(monitor.memUsed, unit: false)) / \(Fmt.memory(monitor.memTotal))")
                        .font(.system(size: 10, weight: .medium).monospacedDigit()).foregroundStyle(Palette.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.07))
                        Capsule()
                            .fill(monitor.memPressure == .normal
                                  ? AnyShapeStyle(LinearGradient(colors: [Palette.brand[0], Palette.brand[1]], startPoint: .leading, endPoint: .trailing))
                                  : AnyShapeStyle(pressureColor))
                            .frame(width: g.size.width * min(1, max(0, monitor.memFraction)))
                            .animation(.easeOut(duration: 0.6), value: monitor.memFraction)
                    }
                }
                .frame(height: 4)
                if monitor.swapUsed > 500_000_000 {
                    Text("Swap : \(Fmt.memory(monitor.swapUsed)) écrits sur le disque")
                        .font(.system(size: 10)).foregroundStyle(monitor.memPressure == .normal ? Palette.textTertiary : pressureColor)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(hoverMem || showMemory ? 0.05 : 0)).padding(2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hoverMem = h } }
        .help("Pression mémoire « \(monitor.memPressure.label) » : c'est l'indicateur qui compte, macOS remplit volontairement la RAM. Cliquez pour voir les apps les plus gourmandes.")
        .popover(isPresented: $showMemory, arrowEdge: .trailing) {
            MemoryPopover(monitor: monitor) {
                showMemory = false
                selection = .monitor
            }
        }
    }
}

/// Top memory consumers, with a one-click quit.
@MainActor
final class MemoryPopoverVM: ObservableObject {
    struct Row: Identifiable {
        let id: Int32
        let name: String
        let bytes: Int64
        let icon: NSImage?
        let quittable: Bool
    }
    @Published var rows: [Row] = []
    @Published var loading = true
    private var timer: Timer?

    func start() {
        load()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in Task { @MainActor in self?.load() } }
    }

    func stop() { timer?.invalidate(); timer = nil }

    func load() {
        Task {
            let procs = await Task.detached { ProcessLister.list() }.value
            // Group helper processes under their app (e.g. "Google Chrome Helper (Renderer)").
            var byApp: [String: (pid: Int32, bytes: Int64, app: NSRunningApplication?)] = [:]
            for p in procs {
                let app = NSRunningApplication(processIdentifier: p.id)
                let key = app?.localizedName ?? p.name.replacingOccurrences(of: #" Helper.*$"#, with: "", options: .regularExpression)
                let cur = byApp[key]
                let main = (app?.activationPolicy == .regular) ? (p.id, app) : (cur?.pid ?? p.id, cur?.app ?? app)
                byApp[key] = (main.0, (cur?.bytes ?? 0) + p.memKB * 1024, main.1)
            }
            let own = ProcessInfo.processInfo.processIdentifier
            rows = byApp.sorted { $0.value.bytes > $1.value.bytes }.prefix(7).map { name, v in
                Row(id: v.pid, name: name, bytes: v.bytes, icon: v.app?.icon,
                    quittable: v.app?.activationPolicy == .regular && v.pid != own)
            }
            loading = false
        }
    }

    func quit(_ r: Row) {
        _ = NSRunningApplication(processIdentifier: r.id)?.terminate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.load() }
    }
}

struct MemoryPopover: View {
    @ObservedObject var monitor: SystemMonitor
    let openMonitor: () -> Void
    @StateObject private var vm = MemoryPopoverVM()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Mémoire").font(.system(size: 14, weight: .bold))
                Spacer()
                Text("Pression \(monitor.memPressure.label.lowercased())").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Text("\(Fmt.memory(monitor.memUsed)) utilisés sur \(Fmt.memory(monitor.memTotal))"
                 + (monitor.swapUsed > 0 ? " · swap \(Fmt.memory(monitor.swapUsed))" : ""))
                .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            Divider()
            if vm.loading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            } else {
                ForEach(vm.rows) { r in
                    HStack(spacing: 8) {
                        if let i = r.icon {
                            Image(nsImage: i).resizable().frame(width: 18, height: 18)
                        } else {
                            Image(systemName: "gearshape.fill").frame(width: 18, height: 18).foregroundStyle(.secondary)
                        }
                        Text(r.name).font(.system(size: 12)).lineLimit(1)
                        Spacer()
                        Text(Fmt.bytes(r.bytes)).font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        Button("Quitter") { vm.quit(r) }
                            .controlSize(.small)
                            .opacity(r.quittable ? 1 : 0).disabled(!r.quittable)
                    }
                }
            }
            Divider()
            Button("Ouvrir le moniteur", action: openMonitor).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(14)
        .frame(width: 330)
        .onAppear { vm.start() }
        .onDisappear { vm.stop() }
    }
}
