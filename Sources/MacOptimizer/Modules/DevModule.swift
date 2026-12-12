import SwiftUI
import AppKit

enum DevTab: Hashable { case models, projects, docker }

@MainActor
final class DevVM: ObservableObject {
    @Published var phase: Phase = .intro
    @Published var tab: DevTab = .models
    @Published var root: URL = FS.home
    @Published var status = ""
    @Published var result = Remover.Result()
    @Published var doneTitle = ""
    @Published var doneDetail = ""

    // Models
    @Published var models: [AIModel] = []
    @Published var selectedModels: Set<String> = []
    @Published var confirmModels = false

    // Projects
    @Published var projects: [CleanCategory] = []
    @Published var inactiveMonths = 3 { didSet { applyInactiveSelection() } }
    @Published var confirmProjects = false
    private var activity: [String: Date] = [:]

    // Docker
    @Published var dockerState: Docker.State = .notInstalled
    @Published var docker = Docker.Report()
    @Published var selImages: Set<String> = []
    @Published var selContainers: Set<String> = []
    @Published var selVolumes: Set<String> = []
    @Published var pruneBuildCache = false
    @Published var dockerBusy = false
    @Published var confirmDocker = false

    private var progress = ScanProgress()

    func scan() {
        phase = .scanning
        progress = ScanProgress()
        let p = progress, r = root
        let timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                let (n, path) = p.snapshot
                self?.status = "\(n.formatted()) dossiers · \(FS.tilde(path))"
            }
        }
        Task {
            async let m = Task.detached(priority: .userInitiated) { AIModelScanner.scan() }.value
            async let pr = Task.detached(priority: .userInitiated) { DevProjectScanner.scan(root: r, progress: p) }.value
            async let ds = Task.detached(priority: .userInitiated) { () -> (Docker.State, Docker.Report) in
                let s = Docker.state
                return (s, s == .running ? Docker.report() : Docker.Report())
            }.value
            let (mods, projs, dock) = await (m, pr, ds)
            timer.invalidate()
            setModels(mods)
            setProjects(projs)
            setDocker(dock.0, dock.1)
            phase = .results
            Memory.relief()
        }
    }

    func cancel() { progress.cancel() }
    func chooseRoot() { if let u = FS.chooseFolder(start: root) { root = u } }

    func reset() {
        phase = .intro
        models = []; projects = []; docker = Docker.Report()
        selectedModels = []; selImages = []; selContainers = []; selVolumes = []
        DispatchQueue.main.async { Memory.relief() }
    }

    func finish(_ title: String, _ detail: String, _ r: Remover.Result) {
        result = r; doneTitle = title; doneDetail = detail
        phase = .done
    }

    // MARK: Models

    func setModels(_ m: [AIModel]) {
        models = m.sorted { ($0.source == .orphan ? 1 : 0, -$0.size) < ($1.source == .orphan ? 1 : 0, -$1.size) }
        // Only leftovers are safe to pick for the user; real models are their choice.
        selectedModels = Set(models.filter { $0.source == .orphan }.map(\.id))
    }

    var modelsTotal: Int64 { models.reduce(0) { $0 + $1.size } }
    var selectedModelsSize: Int64 { models.filter { selectedModels.contains($0.id) }.reduce(0) { $0 + $1.size } }

    func toggleModel(_ id: String) {
        if selectedModels.contains(id) { selectedModels.remove(id) } else { selectedModels.insert(id) }
    }

    func deleteModels() {
        let list = models.filter { selectedModels.contains($0.id) }
        phase = .working
        status = "Suppression de \(list.count) modèle(s)…"
        Task {
            let r = await Task.detached { AIModelScanner.remove(list) }.value
            ActivityLog.shared.add("Développement", "\(r.removed) modèle(s) d'IA supprimé(s)", bytes: r.freed)
            Memory.relief()
            finish("\(Fmt.bytes(r.freed)) libérés", "\(r.removed) modèle(s) supprimé(s). Ils seront retéléchargés si une app en a de nouveau besoin.", r)
        }
    }

    // MARK: Projects

    func setProjects(_ list: [DevProject]) {
        activity = Dictionary(uniqueKeysWithValues: list.map { ($0.path, $0.lastActivity ?? .distantPast) })
        projects = list.map { p in
            let when = p.lastActivity.map { "dernière activité \(DevVM.ago($0))" } ?? "activité inconnue"
            return CleanCategory(id: p.path, title: p.name, icon: "folder.fill",
                                 detail: "\(FS.tilde(p.path)) · \(when)", mode: .delete, items: p.artifacts, preselect: false)
        }
        applyInactiveSelection()
    }

    func applyInactiveSelection() {
        let limit = Calendar.current.date(byAdding: .month, value: -inactiveMonths, to: Date()) ?? Date()
        for i in projects.indices {
            if (activity[projects[i].id] ?? .distantPast) < limit {
                projects[i].selected = Set(projects[i].autoSelectable.map(\.id))
            } else {
                projects[i].selected = []
            }
        }
    }

    var inactiveCount: Int {
        let limit = Calendar.current.date(byAdding: .month, value: -inactiveMonths, to: Date()) ?? Date()
        return projects.filter { (activity[$0.id] ?? .distantPast) < limit }.count
    }

    func cleanProjects() {
        let cats = projects
        phase = .working
        status = "Suppression des dépendances et fichiers de build…"
        Task {
            let r = await Task.detached { Remover.remove(categories: cats) }.value
            ActivityLog.shared.add("Développement", "\(r.removed) dossier(s) de dépendances/build supprimé(s)", bytes: r.freed)
            Memory.relief()
            finish("\(Fmt.bytes(r.freed)) libérés", "\(r.removed) dossier(s) supprimé(s). Relancez l'installation (npm install, cargo build…) quand vous reprendrez ces projets.", r)
        }
    }

    // MARK: Docker

    func setDocker(_ s: Docker.State, _ r: Docker.Report) {
        dockerState = s
        docker = r
        selContainers = Set(r.containers.filter { !$0.running }.map(\.id))
        selImages = Set(r.images.filter { $0.dangling && $0.containers == 0 }.map(\.id))
        selVolumes = []
        pruneBuildCache = r.buildCacheReclaimable > 0
    }

    func refreshDocker() {
        dockerBusy = true
        Task {
            let res = await Task.detached { () -> (Docker.State, Docker.Report) in
                let s = Docker.state
                return (s, s == .running ? Docker.report() : Docker.Report())
            }.value
            setDocker(res.0, res.1)
            dockerBusy = false
        }
    }

    /// Opens Docker Desktop and waits for its engine (up to a minute).
    func startDocker() {
        Docker.start()
        dockerBusy = true
        Task {
            for _ in 0..<30 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if await Task.detached(operation: { Docker.state }).value == .running { break }
            }
            refreshDocker()
        }
    }

    var dockerSelectedSize: Int64 {
        docker.containers.filter { selContainers.contains($0.id) }.reduce(0) { $0 + $1.size }
            + docker.images.filter { selImages.contains($0.id) }.reduce(0) { $0 + $1.size }
            + docker.volumes.filter { selVolumes.contains($0.id) }.reduce(0) { $0 + $1.size }
            + (pruneBuildCache ? docker.buildCacheReclaimable : 0)
    }

    var dockerSelectedCount: Int { selContainers.count + selImages.count + selVolumes.count + (pruneBuildCache ? 1 : 0) }

    func dockerClean() {
        let containers = Array(selContainers), images = Array(selImages), volumes = Array(selVolumes), cache = pruneBuildCache
        let before = docker.usage.reduce(0) { $0 + $1.size }
        phase = .working
        status = "Nettoyage de Docker…"
        Task {
            let (failed, after) = await Task.detached { () -> ([String], Int64) in
                var failed: [String] = []
                func check(_ r: ShellResult, _ what: String) {
                    if !r.ok {
                        let msg = r.err.split(separator: "\n").first.map(String.init) ?? what
                        failed.append(msg)
                    }
                }
                if !containers.isEmpty { check(Docker.run(["rm"] + containers), "conteneurs") }
                // One by one: an image still used by a container must not block the others.
                for id in images { check(Docker.run(["rmi", id]), "image \(id.prefix(12))") }
                if !volumes.isEmpty { check(Docker.run(["volume", "rm"] + volumes), "volumes") }
                if cache { check(Docker.run(["builder", "prune", "-af"]), "cache de build") }
                let after = Docker.report().usage.reduce(0) { $0 + $1.size }
                return (failed, after)
            }.value
            var r = Remover.Result()
            r.freed = max(0, before - after)
            r.removed = containers.count + images.count + volumes.count + (cache ? 1 : 0) - failed.count
            r.failed = failed
            ActivityLog.shared.add("Développement", "Nettoyage Docker (\(r.removed) élément(s))", bytes: r.freed)
            finish("\(Fmt.bytes(r.freed)) libérés dans Docker",
                   "Docker Desktop rend cet espace au Mac automatiquement, en quelques minutes.", r)
        }
    }

    static func ago(_ d: Date) -> String {
        let days = Int(Date().timeIntervalSince(d) / 86_400)
        switch days {
        case ..<1: return "aujourd'hui"
        case 1: return "hier"
        case 2..<31: return "il y a \(days) j"
        case 31..<365: return "il y a \(days / 30) mois"
        default: return "il y a \(days / 365) an\(days >= 730 ? "s" : "")"
        }
    }
}

// MARK: - View

struct DevView: View {
    @ObservedObject var vm: DevVM
    let section = AppSection.devtools

    var body: some View {
        switch vm.phase {
        case .intro:
            HeroView(section: section,
                     subtitle: "Reprenez les dizaines de gigaoctets laissés par les modèles d'IA, les dépendances et Docker.",
                     features: [
                        Feature(icon: "brain.head.profile", title: "Modèles d'IA", detail: "Hugging Face, Ollama et LM Studio, modèle par modèle"),
                        Feature(icon: "shippingbox.fill", title: "Projets inactifs", detail: "node_modules, target, .build, .venv, Pods…"),
                        Feature(icon: "cube.transparent.fill", title: "Docker", detail: "Images, conteneurs arrêtés, volumes et cache de build"),
                        Feature(icon: "calendar.badge.clock", title: "Nettoyage automatique", detail: "Planifiable dans Réglages › Automatisation"),
                     ],
                     action: vm.scan) {
                Button { vm.chooseRoot() } label: {
                    HStack {
                        Image(systemName: "folder.fill")
                        Text("Projets dans : " + (vm.root == FS.home ? "Dossier personnel" : vm.root.lastPathComponent))
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 11))
                    }
                    .padding(10).frame(width: 320).glass(10).contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.top, 6)
            }
        case .scanning:
            ScanningView(section: section, title: "Recherche des modèles, projets et données Docker…", status: vm.status, onCancel: vm.cancel)
        case .working:
            ScanningView(section: section, title: "Nettoyage…", status: vm.status)
        case .done:
            DoneView(section: section, title: vm.doneTitle, detail: vm.doneDetail, failures: vm.result.failed, onClose: vm.reset)
        case .results:
            results
        }
    }

    private var results: some View {
        VStack(spacing: 14) {
            ResultsHeader(title: "Développement", subtitle: "Modèles, dépendances et Docker", onBack: vm.reset)
            HStack {
                TabBar(tabs: [(DevTab.models, "Modèles d'IA · \(Fmt.bytes(vm.modelsTotal))", "brain.head.profile"),
                              (.projects, "Projets · \(Fmt.bytes(vm.projects.total))", "shippingbox.fill"),
                              (.docker, "Docker", "cube.transparent.fill")],
                       selection: $vm.tab, accent: section.accent)
                Spacer()
            }
            Group {
                switch vm.tab {
                case .models: modelsTab
                case .projects: projectsTab
                case .docker: dockerTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(22)
        .alert("Supprimer \(vm.selectedModels.count) modèle(s) ?", isPresented: $vm.confirmModels) {
            Button("Annuler", role: .cancel) {}
            Button("Supprimer définitivement", role: .destructive) { vm.deleteModels() }
        } message: {
            Text("\(Fmt.bytes(vm.selectedModelsSize)) seront libérés tout de suite (sans passer par la corbeille). Un modèle supprimé devra être retéléchargé pour être réutilisé.")
        }
        .alert("Supprimer les dossiers sélectionnés ?", isPresented: $vm.confirmProjects) {
            Button("Annuler", role: .cancel) {}
            Button("Supprimer définitivement", role: .destructive) { vm.cleanProjects() }
        } message: {
            Text("\(vm.projects.selectedCount) dossier(s), \(Fmt.bytes(vm.projects.selectedSize)). Votre code n'est pas touché : seuls les dépendances et fichiers générés sont supprimés.")
        }
        .alert("Nettoyer Docker ?", isPresented: $vm.confirmDocker) {
            Button("Annuler", role: .cancel) {}
            Button("Nettoyer", role: .destructive) { vm.dockerClean() }
        } message: {
            Text(vm.selVolumes.isEmpty
                 ? "Environ \(Fmt.bytes(vm.dockerSelectedSize)). Les images supprimées seront retéléchargées au besoin."
                 : "Attention : \(vm.selVolumes.count) volume(s) sélectionné(s). Les données qu'ils contiennent (bases de données…) seront perdues définitivement.")
        }
    }

    // MARK: Models tab

    private var modelsTab: some View {
        VStack(spacing: 12) {
            if vm.models.isEmpty {
                EmptyState(icon: "brain.head.profile", title: "Aucun modèle d'IA local",
                           detail: "Rien trouvé dans les caches de Hugging Face, Ollama ou LM Studio.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity).glass(16)
            } else {
                HStack(spacing: 10) {
                    ForEach(AIModel.Source.allCases.filter { s in vm.models.contains { $0.source == s } }, id: \.self) { s in
                        let list = vm.models.filter { $0.source == s }
                        sourceCard(s, count: list.count, size: list.reduce(0) { $0 + $1.size })
                    }
                    Spacer()
                }
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(vm.models) { m in modelRow(m) }
                    }.padding(8)
                }
                .glass(16)
                BottomBar(summary: "\(Fmt.bytes(vm.selectedModelsSize)) sélectionnés",
                          detail: "\(vm.selectedModels.count) modèle(s) · suppression définitive",
                          actionTitle: "Supprimer", accent: section.accent, disabled: vm.selectedModels.isEmpty) { vm.confirmModels = true }
            }
        }
    }

    private func sourceCard(_ s: AIModel.Source, count: Int, size: Int64) -> some View {
        HStack(spacing: 10) {
            Image(systemName: s.icon).font(.system(size: 15, weight: .semibold))
                .frame(width: 32, height: 32)
                .background(Circle().fill(section.vivid.opacity(0.85)))
            VStack(alignment: .leading, spacing: 1) {
                Text(s.rawValue).font(.system(size: 12, weight: .semibold))
                Text("\(count) · \(Fmt.bytes(size))").font(.system(size: 11).monospacedDigit()).foregroundStyle(Palette.textSecondary)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .glass(12)
    }

    private func modelRow(_ m: AIModel) -> some View {
        let selected = vm.selectedModels.contains(m.id)
        let idleDays = m.lastUsed.map { Int(Date().timeIntervalSince($0) / 86_400) }
        let risk: Risk = m.source == .orphan ? .safe : .caution
        return HStack(spacing: 12) {
            Button { vm.toggleModel(m.id) } label: { CheckMark(state: selected ? .all : .none, accent: section.accent) }
                .buttonStyle(.plain)
            Image(systemName: m.source.icon).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(section.accent)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(section.accent.opacity(0.13)))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(m.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    if m.source != .orphan { RiskBadge(risk: risk) }
                    if let d = idleDays, d >= 60, m.source != .orphan {
                        Text("Inutilisé depuis \(d / 30) mois").font(.system(size: 9.5, weight: .bold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(section.accent.opacity(0.18))).foregroundStyle(section.accent)
                    }
                }
                Text(m.detail).font(.system(size: 11)).foregroundStyle(Palette.textSecondary).lineLimit(1)
                HStack(spacing: 10) {
                    Text(m.source.rawValue)
                    if let u = m.lastUsed { Text("Utilisé \(DevVM.ago(u))") }
                    if m.sharedSize > 0 { Text("\(Fmt.bytes(m.sharedSize)) partagés avec d'autres modèles (conservés)") }
                }
                .font(.system(size: 10.5)).foregroundStyle(Palette.textTertiary)
            }
            .help(m.source == .orphan ? "Fichiers que plus aucun modèle n'utilise : suppression sans risque."
                  : "Re-téléchargement de \(Fmt.bytes(m.size)) nécessaire si vous en avez de nouveau besoin.")
            Spacer(minLength: 8)
            Text(Fmt.bytes(m.size)).font(.system(size: 13, weight: .semibold).monospacedDigit())
                .frame(width: 90, alignment: .trailing)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(selected ? section.accent.opacity(0.12) : .clear))
        .contentShape(Rectangle())
        .onTapGesture { vm.toggleModel(m.id) }
        .contextMenu {
            Button("Afficher dans le Finder") { FS.reveal([URL(fileURLWithPath: m.paths.first ?? m.id)]) }
        }
    }

    // MARK: Projects tab

    private var projectsTab: some View {
        VStack(spacing: 12) {
            if vm.projects.isEmpty {
                EmptyState(icon: "shippingbox", title: "Aucun dossier de dépendances trouvé",
                           detail: "Aucun node_modules, target, .build, .venv ou Pods dans \(FS.tilde(vm.root.path)).")
                    .frame(maxWidth: .infinity, maxHeight: .infinity).glass(16)
            } else {
                HStack(spacing: 10) {
                    Text("Sélectionner les projets inactifs depuis").font(.system(size: 12)).foregroundStyle(Palette.textSecondary)
                    Picker("", selection: $vm.inactiveMonths) {
                        Text("1 mois").tag(1)
                        Text("3 mois").tag(3)
                        Text("6 mois").tag(6)
                        Text("1 an").tag(12)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 280)
                    Text("\(vm.inactiveCount) sur \(vm.projects.count)").font(.system(size: 12, weight: .semibold))
                    Spacer()
                }
                CategoryResultsView(categories: $vm.projects, accent: section.accent)
                BottomBar(summary: "\(Fmt.bytes(vm.projects.selectedSize)) sélectionnés",
                          detail: "\(vm.projects.selectedCount) dossier(s) · votre code n'est jamais touché",
                          actionTitle: "Nettoyer", accent: section.accent, disabled: vm.projects.selectedCount == 0) { vm.confirmProjects = true }
            }
        }
    }

    // MARK: Docker tab

    @ViewBuilder private var dockerTab: some View {
        switch vm.dockerState {
        case .notInstalled:
            EmptyState(icon: "cube.transparent", title: "Docker n'est pas installé")
                .frame(maxWidth: .infinity, maxHeight: .infinity).glass(16)
        case .stopped:
            VStack(spacing: 14) {
                Image(systemName: "cube.transparent").font(.system(size: 44, weight: .light)).foregroundStyle(section.accent)
                Text("Docker n'est pas démarré").font(.system(size: 18, weight: .bold))
                Text("Le moteur Docker doit tourner pour lister les images, conteneurs et volumes.")
                    .font(.system(size: 12)).foregroundStyle(Palette.textSecondary)
                if vm.docker.diskImage > 0 {
                    Text("Disque virtuel de Docker : \(Fmt.bytes(vm.docker.diskImage))").font(.system(size: 12, weight: .semibold))
                }
                HStack {
                    if vm.dockerBusy {
                        ProgressView().controlSize(.small)
                        Text("Démarrage de Docker…").font(.system(size: 12))
                    } else {
                        Button("Démarrer Docker") { vm.startDocker() }.buttonStyle(PillButtonStyle(color: section.accent.opacity(0.75)))
                        Button("Réessayer") { vm.refreshDocker() }.buttonStyle(PillButtonStyle())
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).glass(16)
        case .running:
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    ForEach(vm.docker.usage) { u in usageCard(u) }
                    Spacer()
                    Button { vm.refreshDocker() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(PillButtonStyle()).disabled(vm.dockerBusy)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        if vm.docker.buildCache > 0 {
                            groupHeader("Cache de build", "Couches intermédiaires de docker build, recréées au prochain build.")
                            dockerRow(icon: "hammer.fill", title: "Cache de build", subtitle: "Récupérable : \(Fmt.bytes(vm.docker.buildCacheReclaimable))",
                                      size: vm.docker.buildCacheReclaimable, risk: .safe, selected: vm.pruneBuildCache) { vm.pruneBuildCache.toggle() }
                        }
                        let stopped = vm.docker.containers.filter { !$0.running }
                        if !stopped.isEmpty {
                            groupHeader("Conteneurs arrêtés", "Leur contenu non sauvegardé dans un volume sera perdu.")
                            ForEach(stopped) { c in
                                dockerRow(icon: "shippingbox", title: c.name, subtitle: "\(c.image) · \(c.status)", size: c.size, risk: .safe,
                                          selected: vm.selContainers.contains(c.id)) { toggle(&vm.selContainers, c.id) }
                            }
                        }
                        if !vm.docker.images.isEmpty {
                            groupHeader("Images", "Une image utilisée par un conteneur ne peut pas être supprimée.")
                            ForEach(vm.docker.images) { i in
                                dockerRow(icon: "square.stack.3d.up.fill", title: i.name,
                                          subtitle: i.containers > 0 ? "Utilisée par \(i.containers) conteneur(s) · \(i.created)" : "Inutilisée · \(i.created)",
                                          size: i.size, risk: i.dangling ? .safe : .caution,
                                          selected: vm.selImages.contains(i.id), disabled: i.containers > 0) { toggle(&vm.selImages, i.id) }
                            }
                        }
                        let unused = vm.docker.volumes.filter { $0.links == 0 }
                        if !unused.isEmpty {
                            groupHeader("Volumes inutilisés", "Ils peuvent contenir des données (bases de données…) : jamais cochés automatiquement.")
                            ForEach(unused) { v in
                                dockerRow(icon: "externaldrive.fill", title: v.anonymous ? "Volume anonyme \(v.name.prefix(12))" : v.name,
                                          subtitle: "Attaché à aucun conteneur", size: v.size, risk: .sensitive,
                                          selected: vm.selVolumes.contains(v.id)) { toggle(&vm.selVolumes, v.id) }
                            }
                        }
                        if vm.dockerSelectedCount == 0 && vm.docker.images.isEmpty && vm.docker.containers.isEmpty {
                            EmptyState(icon: "checkmark.circle", title: "Docker est déjà propre").frame(maxWidth: .infinity).padding(.top, 40)
                        }
                    }
                    .padding(10)
                }
                .glass(16)
                BottomBar(summary: "\(Fmt.bytes(vm.dockerSelectedSize)) sélectionnés",
                          detail: "\(vm.dockerSelectedCount) élément(s)" + (vm.docker.diskImage > 0 ? " · disque virtuel Docker : \(Fmt.bytes(vm.docker.diskImage))" : ""),
                          actionTitle: "Nettoyer", accent: section.accent, disabled: vm.dockerSelectedCount == 0) { vm.confirmDocker = true }
            }
        }
    }

    private func toggle(_ set: inout Set<String>, _ id: String) {
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
    }

    private func usageCard(_ u: Docker.Usage) -> some View {
        let names = ["Images": "Images", "Containers": "Conteneurs", "Local Volumes": "Volumes", "Build Cache": "Cache de build"]
        return VStack(alignment: .leading, spacing: 2) {
            Text(names[u.type] ?? u.type).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.textSecondary)
            Text(Fmt.bytes(u.size)).font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
            Text("\(Fmt.bytes(u.reclaimable)) récupérables").font(.system(size: 10.5)).foregroundStyle(section.accent)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(minWidth: 130, alignment: .leading)
        .glass(12)
    }

    private func groupHeader(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title.uppercased()).font(.system(size: 10.5, weight: .bold)).tracking(0.6).foregroundStyle(Palette.textSecondary)
            Text(detail).font(.system(size: 11)).foregroundStyle(Palette.textTertiary)
        }
        .padding(.top, 10).padding(.horizontal, 6).padding(.bottom, 2)
    }

    private func dockerRow(icon: String, title: String, subtitle: String, size: Int64, risk: Risk,
                           selected: Bool, disabled: Bool = false, toggle: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Button(action: toggle) { CheckMark(state: selected ? .all : .none, accent: section.accent) }
                .buttonStyle(.plain).disabled(disabled).opacity(disabled ? 0.3 : 1)
            Image(systemName: icon).frame(width: 22).foregroundStyle(section.accent)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    if risk > .safe { RiskBadge(risk: risk) }
                }
                Text(subtitle).font(.system(size: 11)).foregroundStyle(Palette.textTertiary).lineLimit(1)
            }
            Spacer()
            Text(Fmt.bytes(size)).font(.system(size: 12, weight: .semibold).monospacedDigit()).frame(width: 80, alignment: .trailing)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9).fill(selected ? (risk == .sensitive ? risk.color.opacity(0.14) : section.accent.opacity(0.12)) : .clear))
        .contentShape(Rectangle())
        .onTapGesture { if !disabled { toggle() } }
        .opacity(disabled ? 0.6 : 1)
    }
}
