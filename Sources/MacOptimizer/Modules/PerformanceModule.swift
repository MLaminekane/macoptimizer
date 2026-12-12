import SwiftUI
import AppKit

enum PerformanceTab: Hashable { case maintenance, login, background, processes }

@MainActor
final class PerformanceVM: ObservableObject {
    @Published var phase: Phase = .intro
    @Published var tab: PerformanceTab = .maintenance
    @Published var status = ""
    @Published var selectedTasks: Set<String> = ["ram", "dns", "quicklook"]
    @Published var taskResults: [String: Bool] = [:]
    @Published var runningTasks = false
    @Published var loginItems: [LoginItem] = []
    @Published var loginError: String?
    @Published var agents: [LaunchItem] = []
    @Published var showApple = false
    @Published var processes: [ProcInfo] = []
    @Published var sortByMemory = true
    @Published var message: String?
    private var procTimer: Timer?

    func scan() {
        phase = .scanning
        Task {
            status = "Lecture des éléments d'ouverture…"
            let li = await Task.detached { LoginItems.list() }.value
            loginItems = li.items
            loginError = li.error
            status = "Analyse des éléments en arrière-plan…"
            agents = await Task.detached { LaunchScanner.scan() }.value
            status = "Liste des processus…"
            await refreshProcesses()
            phase = .results
        }
    }

    func runTasks() {
        let tasks = Maintenance.tasks.filter { selectedTasks.contains($0.id) }
        guard !tasks.isEmpty else { return }
        runningTasks = true
        taskResults = [:]
        Task {
            let res = await Task.detached { Maintenance.run(tasks) }.value
            for (k, v) in res { taskResults[k] = v.ok }
            runningTasks = false
            let okCount = res.values.filter(\.ok).count
            ActivityLog.shared.add("Performance", "\(okCount)/\(tasks.count) tâche(s) de maintenance exécutée(s)")
        }
    }

    func removeLogin(_ item: LoginItem) {
        Task {
            let r = await Task.detached { LoginItems.remove(item) }.value
            if r.ok {
                loginItems.removeAll { $0.id == item.id }
                ActivityLog.shared.add("Performance", "Élément d'ouverture retiré : \(item.name)")
            } else { message = r.combined }
        }
    }

    func addLogin() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            let r = await Task.detached { LoginItems.add(url) }.value
            if !r.ok { message = r.combined }
            loginItems = await Task.detached { LoginItems.list().items }.value
        }
    }

    func toggleAgent(_ item: LaunchItem, enabled: Bool) {
        Task {
            let r = await Task.detached { LaunchScanner.setEnabled(item, enabled: enabled) }.value
            if r.ok, let i = agents.firstIndex(where: { $0.id == item.id }) {
                agents[i].disabled = !enabled
                ActivityLog.shared.add("Performance", "\(enabled ? "Activé" : "Désactivé") : \(item.label)")
            } else if !r.ok { message = r.combined }
        }
    }

    func refreshProcesses() async {
        processes = await Task.detached { ProcessLister.list() }.value
    }

    func startProcTimer() {
        procTimer?.invalidate()
        procTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refreshProcesses() }
        }
    }

    func stopProcTimer() { procTimer?.invalidate(); procTimer = nil }

    func kill(_ p: ProcInfo, force: Bool) {
        if ProcessLister.terminate(p.id, force: force) {
            ActivityLog.shared.add("Performance", "Processus arrêté : \(p.name)")
            Task { try? await Task.sleep(nanoseconds: 600_000_000); await refreshProcesses() }
        } else {
            message = "Impossible d'arrêter « \(p.name) » (processus système ou d'un autre utilisateur)."
        }
    }

    func reset() { phase = .intro; stopProcTimer() }
}

struct PerformanceView: View {
    @ObservedObject var vm: PerformanceVM
    @EnvironmentObject var monitor: SystemMonitor
    let section = AppSection.performance

    var body: some View {
        switch vm.phase {
        case .intro:
            HeroView(section: section,
                     subtitle: "Gardez votre Mac au top grâce à la maintenance recommandée et au contrôle de ce qui se lance au démarrage.",
                     features: [
                        Feature(icon: "wrench.and.screwdriver.fill", title: "Tâches de maintenance", detail: "RAM, DNS, Spotlight, Launch Services…"),
                        Feature(icon: "power", title: "Éléments d'ouverture", detail: "Apps lancées à la connexion"),
                        Feature(icon: "gearshape.2.fill", title: "Éléments en arrière-plan", detail: "Agents et démons à activer ou désactiver"),
                        Feature(icon: "cpu.fill", title: "Processus gourmands", detail: "Repérez et arrêtez ce qui ralentit le Mac"),
                     ],
                     action: vm.scan)
        case .scanning, .working, .done:
            ScanningView(section: section, title: "Analyse des performances…", status: vm.status)
        case .results:
            VStack(spacing: 14) {
                ResultsHeader(title: "Performance",
                              subtitle: "CPU \(Fmt.percent(monitor.cpu)) · RAM \(Fmt.percent(monitor.memFraction)) · \(vm.loginItems.count) élément(s) d'ouverture",
                              onBack: vm.reset)
                HStack {
                    TabBar(tabs: [(PerformanceTab.maintenance, "Maintenance", "wrench.and.screwdriver.fill"),
                                  (.login, "Ouverture", "power"),
                                  (.background, "Arrière-plan", "gearshape.2.fill"),
                                  (.processes, "Processus", "cpu.fill")],
                           selection: $vm.tab, accent: section.accent)
                    Spacer()
                }
                Group {
                    switch vm.tab {
                    case .maintenance: maintenance
                    case .login: login
                    case .background: background
                    case .processes: processes
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(22)
            .onChange(of: vm.tab) { _, t in if t == .processes { vm.startProcTimer() } else { vm.stopProcTimer() } }
            .alert(item: Binding(get: { vm.message.map { MessageBox(text: $0) } }, set: { _ in vm.message = nil })) { m in
                Alert(title: Text(m.text))
            }
        }
    }

    // MARK: Maintenance

    private var maintenance: some View {
        VStack(spacing: 12) {
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(Maintenance.tasks) { t in
                        let on = vm.selectedTasks.contains(t.id)
                        HStack(spacing: 14) {
                            CheckMark(state: on ? .all : .none, accent: section.accent)
                            Image(systemName: t.icon).font(.system(size: 16)).frame(width: 36, height: 36)
                                .background(RoundedRectangle(cornerRadius: 10).fill(section.accent.opacity(0.45)))
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(t.title).font(.system(size: 14, weight: .semibold))
                                    if t.admin {
                                        Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                                            .help("Nécessite le mot de passe administrateur")
                                    }
                                }
                                Text(t.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                            }
                            Spacer()
                            if let ok = vm.taskResults[t.id] {
                                Image(systemName: ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                    .foregroundStyle(ok ? .green : .red).font(.system(size: 18))
                            }
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12).fill(on ? section.accent.opacity(0.12) : .white.opacity(0.04)))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if on { vm.selectedTasks.remove(t.id) } else { vm.selectedTasks.insert(t.id) }
                        }
                    }
                }.padding(8)
            }
            .glass(16)
            BottomBar(summary: "\(vm.selectedTasks.count) tâche(s) sélectionnée(s)",
                      detail: vm.runningTasks ? "Exécution en cours…" : "Les tâches marquées d'un cadenas demandent votre mot de passe une seule fois",
                      actionTitle: vm.runningTasks ? "En cours…" : "Exécuter", accent: section.accent,
                      disabled: vm.selectedTasks.isEmpty || vm.runningTasks, action: vm.runTasks)
        }
    }

    // MARK: Login items

    private var login: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Applications ouvertes automatiquement à la connexion. Moins il y en a, plus le démarrage est rapide.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                Spacer()
                Button { vm.addLogin() } label: { Label("Ajouter", systemImage: "plus") }.buttonStyle(PillButtonStyle())
                Button("Réglages Système") { FS.open("x-apple.systempreferences:com.apple.LoginItems-Settings.extension") }
                    .buttonStyle(PillButtonStyle())
            }
            if let err = vm.loginError {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text("Accès à System Events refusé. Autorisez MacOptimizer dans Réglages > Confidentialité > Automatisation. (\(err))")
                        .font(.system(size: 12))
                    Spacer()
                    Button("Ouvrir") { FS.open("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") }
                        .buttonStyle(PillButtonStyle())
                }.padding(10).glass(10)
            }
            if vm.loginItems.isEmpty {
                EmptyState(icon: "power", title: "Aucun élément d'ouverture", detail: "Les apps modernes peuvent aussi apparaître dans l'onglet Arrière-plan.").glass(16)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(vm.loginItems) { item in
                            HStack(spacing: 12) {
                                FileIcon(url: URL(fileURLWithPath: item.path), size: 32)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name).font(.system(size: 14, weight: .semibold))
                                    Text(item.path).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer()
                                Button("Retirer") { vm.removeLogin(item) }.buttonStyle(PillButtonStyle(color: Color.red.opacity(0.4)))
                            }
                            .padding(12).background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.05)))
                        }
                    }.padding(8)
                }.glass(16)
            }
        }
    }

    // MARK: Background

    private var background: some View {
        let list = vm.showApple ? vm.agents : vm.agents.filter { !$0.label.hasPrefix("com.apple.") }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Services lancés en arrière-plan par les apps (mises à jour automatiques, assistants…). Désactivez ceux dont vous n'avez pas besoin.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                Spacer()
                Toggle("Afficher Apple", isOn: $vm.showApple).toggleStyle(.switch).font(.system(size: 12))
            }
            if list.isEmpty {
                EmptyState(icon: "gearshape.2", title: "Aucun service tiers en arrière-plan").glass(16)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(list) { item in
                            LaunchItemRow(item: item, accent: section.accent, toggle: { vm.toggleAgent(item, enabled: $0) })
                        }
                    }.padding(8)
                }.glass(16)
            }
        }
    }

    // MARK: Processes

    private var processes: some View {
        let sorted = vm.processes.sorted { vm.sortByMemory ? $0.memKB > $1.memKB : $0.cpu > $1.cpu }.prefix(60)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("", selection: $vm.sortByMemory) {
                    Text("Par mémoire").tag(true)
                    Text("Par CPU").tag(false)
                }.pickerStyle(.segmented).frame(width: 240).labelsHidden()
                Spacer()
                Text("Actualisé toutes les 3 s").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
            }
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(Array(sorted)) { p in
                        HStack(spacing: 10) {
                            if let icon = NSRunningApplication(processIdentifier: p.id)?.icon {
                                Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                            } else {
                                Image(systemName: "terminal").frame(width: 22, height: 22).foregroundStyle(.white.opacity(0.5))
                            }
                            Text(p.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text("PID \(p.id) · \(p.user)").font(.system(size: 10)).foregroundStyle(.white.opacity(0.45))
                            Spacer()
                            Text(String(format: "%.1f %%", p.cpu)).font(.system(size: 12).monospacedDigit()).frame(width: 70, alignment: .trailing)
                                .foregroundStyle(p.cpu > 50 ? .orange : .white)
                            Text(Fmt.bytes(p.memKB * 1024)).font(.system(size: 12).monospacedDigit()).frame(width: 80, alignment: .trailing)
                            Menu {
                                Button("Quitter") { vm.kill(p, force: false) }
                                Button("Forcer à quitter", role: .destructive) { vm.kill(p, force: true) }
                            } label: { Image(systemName: "xmark.circle") }
                                .menuStyle(.borderlessButton).frame(width: 30)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.03)))
                    }
                }.padding(8)
            }.glass(16)
        }
    }
}
