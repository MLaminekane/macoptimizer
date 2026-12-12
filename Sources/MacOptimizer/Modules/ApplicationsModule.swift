import SwiftUI
import AppKit

enum AppsTab: Hashable { case uninstaller, leftovers, updates }
enum AppSort: Hashable { case name, size, lastUsed }

@MainActor
final class ApplicationsVM: ObservableObject {
    @Published var phase: Phase = .intro
    @Published var tab: AppsTab = .uninstaller
    @Published var status = ""
    @Published var apps: [AppEntry] = []
    @Published var selectedApp: AppEntry?
    @Published var related: [CleanItem] = []
    @Published var relatedSelected: Set<String> = []
    @Published var loadingRelated = false
    @Published var search = ""
    @Published var sort: AppSort = .size
    @Published var leftovers: [CleanCategory] = []
    @Published var outdated: [OutdatedPackage] = []
    @Published var upgrading: Set<String> = []
    @Published var brewBusy = false
    @Published var macUpdates: [String]?
    @Published var checkingMac = false
    @Published var message: String?
    @Published var confirmUninstall = false
    @Published var confirmReset = false
    @Published var confirmLeftovers = false
    @Published var needsAppManagement = false

    func scan() {
        phase = .scanning
        Task {
            status = "Recherche des applications…"
            var list = await Task.detached(priority: .userInitiated) { AppScanner.list() }.value
            apps = list
            status = "Recherche des restes d'apps désinstallées…"
            let snapshot = list
            leftovers = await Task.detached { AppScanner.leftovers(installedApps: snapshot) }.value
            if Brew.path != nil {
                status = "Recherche de mises à jour…"
                outdated = await Task.detached { Brew.outdated() }.value
            }
            phase = .results
            // Sizes computed progressively in the background.
            for i in list.indices {
                let u = list[i].url
                let s = await Task.detached(priority: .utility) { FS.size(u) }.value
                list[i].size = s
                if let idx = apps.firstIndex(where: { $0.id == list[i].id }) { apps[idx].size = s }
                if selectedApp?.id == list[i].id { selectedApp?.size = s }
            }
        }
    }

    var filteredApps: [AppEntry] {
        let base = search.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(search) }
        switch sort {
        case .name: return base
        case .size: return base.sorted { $0.size > $1.size }
        case .lastUsed: return base.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        }
    }

    func select(_ app: AppEntry) {
        selectedApp = app
        related = []
        relatedSelected = []
        loadingRelated = true
        Task {
            let r = await Task.detached { AppScanner.relatedFiles(for: app) }.value
            guard selectedApp?.id == app.id else { return }
            related = r
            relatedSelected = Set(r.filter { $0.risk < .sensitive }.map(\.id))
            loadingRelated = false
        }
    }

    var relatedSize: Int64 { related.filter { relatedSelected.contains($0.id) }.reduce(0) { $0 + $1.size } }

    func uninstall(keepApp: Bool) {
        guard let app = selectedApp else { return }
        let files = related.filter { relatedSelected.contains($0.id) }
        phase = .working
        status = keepApp ? "Réinitialisation de \(app.name)…" : "Désinstallation de \(app.name)…"
        Task {
            AppScanner.quit(app)
            try? await Task.sleep(nanoseconds: 800_000_000)
            var r = await Task.detached { Remover.remove(files, mode: .trash) }.value
            if !keepApp {
                let ar = await Task.detached { Remover.remove([CleanItem(url: app.url, size: app.size)], mode: .trash) }.value
                r.freed += ar.freed
                r.failed += ar.failed
                if ar.failed.isEmpty { apps.removeAll { $0.id == app.id } }
            }
            ActivityLog.shared.add("Applications", (keepApp ? "Réinitialisée : " : "Désinstallée : ") + app.name, bytes: r.freed)
            if !keepApp && r.failed.contains(app.url.lastPathComponent) {
                needsAppManagement = true
                message = "macOS a bloqué la suppression de \(app.name).\n\nActivez MacOptimizer dans Réglages Système > Confidentialité et sécurité > Gestion des apps, puis réessayez."
                FS.openAppManagementSettings()
            } else {
                message = r.failed.isEmpty
                    ? "\(app.name) a été \(keepApp ? "réinitialisée" : "désinstallée") (\(Fmt.bytes(r.freed)) placés dans la corbeille)."
                    : "Terminé avec \(r.failed.count) échec(s) : \(r.failed.joined(separator: ", "))"
            }
            selectedApp = keepApp ? app : nil
            related = []
            if keepApp { select(app) }
            phase = .results
        }
    }

    func removeLeftovers() {
        let cats = leftovers
        Task {
            let r = await Task.detached { Remover.remove(categories: cats) }.value
            ActivityLog.shared.add("Applications", "Restes d'apps supprimés (\(r.removed))", bytes: r.freed)
            message = "\(Fmt.bytes(r.freed)) de restes placés dans la corbeille."
            let snapshot = apps
            leftovers = await Task.detached { AppScanner.leftovers(installedApps: snapshot) }.value
        }
    }

    func upgrade(_ pkgs: [OutdatedPackage]) {
        for p in pkgs { upgrading.insert(p.id) }
        Task {
            var failed: [String] = []
            for p in pkgs {
                let r = await Task.detached { Brew.upgrade(p) }.value
                upgrading.remove(p.id)
                if r.ok {
                    outdated.removeAll { $0.id == p.id }
                    ActivityLog.shared.add("Applications", "Mis à jour : \(p.name) → \(p.current)")
                } else {
                    failed.append(p.name + " : " + (r.err.split(separator: "\n").last.map(String.init) ?? "erreur"))
                }
            }
            if !failed.isEmpty { message = "Échecs :\n" + failed.joined(separator: "\n") }
        }
    }

    func brewRefresh() {
        brewBusy = true
        Task {
            _ = await Task.detached { Brew.update() }.value
            outdated = await Task.detached { Brew.outdated() }.value
            brewBusy = false
        }
    }

    func brewCleanup() {
        brewBusy = true
        Task {
            let r = await Task.detached { Brew.cleanup() }.value
            brewBusy = false
            message = r.ok ? "Cache Homebrew nettoyé.\n" + (r.out.split(separator: "\n").last.map(String.init) ?? "") : r.combined
            ActivityLog.shared.add("Applications", "Nettoyage du cache Homebrew")
        }
    }

    func checkMac() {
        checkingMac = true
        Task {
            macUpdates = await Task.detached { SystemUpdates.list() }.value
            checkingMac = false
        }
    }

    func reset() { phase = .intro; selectedApp = nil }
}

struct ApplicationsView: View {
    @ObservedObject var vm: ApplicationsVM
    let section = AppSection.applications

    var body: some View {
        switch vm.phase {
        case .intro:
            HeroView(section: section,
                     subtitle: "Prenez le contrôle de vos applications : désinstallez-les proprement, mettez-les à jour et supprimez leurs restes.",
                     features: [
                        Feature(icon: "xmark.app.fill", title: "Désinstallateur", detail: "Supprime l'app et tous ses fichiers associés"),
                        Feature(icon: "arrow.up.circle.fill", title: "Mises à jour", detail: "Homebrew, macOS et App Store"),
                        Feature(icon: "folder.badge.questionmark", title: "Restes de fichiers", detail: "Données d'apps déjà supprimées"),
                     ],
                     action: vm.scan)
        case .scanning, .working, .done:
            ScanningView(section: section, title: "Applications…", status: vm.status)
        case .results:
            VStack(spacing: 14) {
                ResultsHeader(title: "Applications", subtitle: "\(vm.apps.count) apps · \(Fmt.bytes(vm.apps.reduce(0) { $0 + $1.size })) au total",
                              onBack: vm.reset)
                HStack {
                    TabBar(tabs: [(AppsTab.uninstaller, "Désinstallateur", "xmark.app.fill"),
                                  (.leftovers, "Restes (\(vm.leftovers.reduce(0) { $0 + $1.items.count }))", "folder.badge.questionmark"),
                                  (.updates, "Mises à jour (\(vm.outdated.count))", "arrow.up.circle.fill")],
                           selection: $vm.tab, accent: section.accent)
                    Spacer()
                }
                Group {
                    switch vm.tab {
                    case .uninstaller: uninstaller
                    case .leftovers: leftoversTab
                    case .updates: updates
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(22)
            .alert(item: Binding(get: { vm.message.map { MessageBox(text: $0) } }, set: { _ in vm.message = nil })) { m in
                Alert(title: Text(m.text))
            }
        }
    }

    // MARK: Uninstaller

    private var uninstaller: some View {
        HStack(spacing: 14) {
            VStack(spacing: 8) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.5))
                    TextField("Rechercher", text: $vm.search).textFieldStyle(.plain)
                }
                .padding(8).background(RoundedRectangle(cornerRadius: 9).fill(.black.opacity(0.2)))
                Picker("", selection: $vm.sort) {
                    Text("Taille").tag(AppSort.size)
                    Text("Nom").tag(AppSort.name)
                    Text("Inutilisées").tag(AppSort.lastUsed)
                }.pickerStyle(.segmented).labelsHidden()
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(vm.filteredApps) { app in
                            HStack(spacing: 10) {
                                FileIcon(url: app.url, size: 30)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(app.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                    Text(app.lastUsed.map { "Utilisée le \(Fmt.date($0))" } ?? "Jamais ouverte")
                                        .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5))
                                }
                                Spacer()
                                Text(app.size > 0 ? Fmt.bytes(app.size) : "…").font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 10).fill(vm.selectedApp?.id == app.id ? Color.white.opacity(0.15) : .clear))
                            .contentShape(Rectangle())
                            .onTapGesture { vm.select(app) }
                        }
                    }
                }
            }
            .padding(10)
            .frame(width: 330)
            .glass(16)

            Group {
                if let app = vm.selectedApp { appDetail(app) }
                else { EmptyState(icon: "square.grid.2x2", title: "Sélectionnez une application", detail: "pour voir ses fichiers et la désinstaller proprement.") }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glass(16)
        }
    }

    private func appDetail(_ app: AppEntry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                FileIcon(url: app.url, size: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(app.name).font(.system(size: 22, weight: .bold))
                    Text([app.version.map { "Version \($0)" }, app.bundleId].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                    Text("App : \(Fmt.bytes(app.size)) · Fichiers associés : \(Fmt.bytes(vm.relatedSize))")
                        .font(.system(size: 12, weight: .medium))
                }
                Spacer()
                Button { FS.reveal([app.url]) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(PillButtonStyle())
            }
            if vm.needsAppManagement {
                HStack(spacing: 10) {
                    Image(systemName: "hand.raised.fill").foregroundStyle(.yellow)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Autorisation « Gestion des apps » requise").font(.system(size: 12, weight: .semibold))
                        Text("macOS l'exige pour supprimer des applications, même avec Touch ID.").font(.system(size: 11)).foregroundStyle(Palette.textSecondary)
                    }
                    Spacer()
                    Button("Ouvrir") { FS.openAppManagementSettings() }.buttonStyle(PillButtonStyle())
                    Button("C'est fait") { vm.needsAppManagement = false }.buttonStyle(PillButtonStyle())
                }.padding(10).glass(10)
            }
            if app.isApple {
                HStack {
                    Image(systemName: "applelogo")
                    Text("Application Apple : elle ne peut pas être désinstallée sans risque. Vous pouvez néanmoins réinitialiser ses données.").font(.system(size: 12))
                }.padding(10).glass(10)
            }
            Text("Fichiers associés").font(.system(size: 14, weight: .semibold))
            if vm.loadingRelated {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.related.isEmpty {
                EmptyState(icon: "doc", title: "Aucun fichier associé trouvé")
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(vm.related) { item in
                            ItemRow(item: item, selected: vm.relatedSelected.contains(item.id), accent: section.accent) {
                                if vm.relatedSelected.contains(item.id) { vm.relatedSelected.remove(item.id) } else { vm.relatedSelected.insert(item.id) }
                            }
                        }
                    }
                }
            }
            HStack {
                Button("Réinitialiser l'app") { vm.confirmReset = true }
                    .buttonStyle(PillButtonStyle()).disabled(vm.relatedSelected.isEmpty)
                    .help("Supprime les réglages et données sélectionnés, conserve l'application")
                Spacer()
                Button("Désinstaller (\(Fmt.bytes(app.size + vm.relatedSize)))") { vm.confirmUninstall = true }
                    .buttonStyle(PillButtonStyle(color: Color.red.opacity(0.55), large: true))
                    .disabled(app.isApple)
            }
        }
        .padding(18)
        .alert("Désinstaller \(app.name) ?", isPresented: $vm.confirmUninstall) {
            Button("Annuler", role: .cancel) {}
            Button("Désinstaller", role: .destructive) { vm.uninstall(keepApp: false) }
        } message: {
            let sens = vm.related.filter { vm.relatedSelected.contains($0.id) && $0.risk == .sensitive }
            Text("L'application sera fermée puis placée dans la corbeille avec \(vm.relatedSelected.count) fichier(s) associé(s)."
                 + (sens.isEmpty ? "" : "\n\n⚠️ Inclut des données sensibles de l'app (documents, comptes) : \(sens.prefix(3).map(\.name).joined(separator: ", ")). Elles seront perdues si vous la réinstallez."))
        }
        .alert("Réinitialiser \(app.name) ?", isPresented: $vm.confirmReset) {
            Button("Annuler", role: .cancel) {}
            Button("Réinitialiser", role: .destructive) { vm.uninstall(keepApp: true) }
        } message: { Text("Les réglages et données sélectionnés iront à la corbeille. L'app repartira comme au premier lancement.") }
    }

    // MARK: Leftovers

    private var leftoversTab: some View {
        VStack(spacing: 12) {
            if vm.leftovers.isEmpty {
                EmptyState(icon: "checkmark.circle", title: "Aucun reste trouvé", detail: "Vos apps désinstallées n'ont rien laissé derrière elles.").glass(16)
            } else {
                CategoryResultsView(categories: $vm.leftovers, accent: section.accent)
                BottomBar(summary: "\(Fmt.bytes(vm.leftovers.selectedSize)) sélectionnés",
                          detail: "Placés dans la corbeille : vous pourrez les restaurer", actionTitle: "Supprimer",
                          accent: section.accent, disabled: vm.leftovers.selectedCount == 0) { vm.confirmLeftovers = true }
            }
        }
        .alert(vm.leftovers.selectedSensitive.isEmpty ? "Supprimer \(vm.leftovers.selectedCount) élément(s) ?"
               : "⚠️ \(vm.leftovers.selectedSensitive.count) élément(s) sensible(s)", isPresented: $vm.confirmLeftovers) {
            Button("Annuler", role: .cancel) {}
            if !vm.leftovers.selectedSensitive.isEmpty {
                Button("Exclure les éléments sensibles") { vm.leftovers.deselectSensitive(); vm.removeLeftovers() }
            }
            Button("Supprimer", role: .destructive) { vm.removeLeftovers() }
        } message: {
            Text(vm.leftovers.selectedSensitive.isEmpty
                 ? "Ces fichiers semblent appartenir à des apps désinstallées. Ils seront placés dans la corbeille."
                 : "Certains dossiers peuvent contenir des documents ou bases de données :\n" + vm.leftovers.selectedSensitive.prefix(5).map { "• \($0.name) (\(Fmt.bytes($0.size)))" }.joined(separator: "\n") + "\n\nIls iront à la corbeille (récupérables).")
        }
    }

    // MARK: Updates

    private var updates: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Homebrew", systemImage: "mug.fill").font(.system(size: 16, weight: .semibold))
                        Spacer()
                        if vm.brewBusy { ProgressView().controlSize(.small) }
                        if Brew.path != nil {
                            Button("Actualiser") { vm.brewRefresh() }.buttonStyle(PillButtonStyle()).disabled(vm.brewBusy)
                            Button("Nettoyer le cache") { vm.brewCleanup() }.buttonStyle(PillButtonStyle()).disabled(vm.brewBusy)
                            Button("Tout mettre à jour") { vm.upgrade(vm.outdated) }
                                .buttonStyle(PillButtonStyle(color: section.accent.opacity(0.6))).disabled(vm.outdated.isEmpty || !vm.upgrading.isEmpty)
                        }
                    }
                    if Brew.path == nil {
                        Text("Homebrew n'est pas installé. Installez-le depuis brew.sh pour gérer les mises à jour de vos apps et outils.")
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                    } else if vm.outdated.isEmpty {
                        Text("Tout est à jour.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                    } else {
                        ForEach(vm.outdated) { p in
                            HStack(spacing: 10) {
                                Image(systemName: p.cask ? "app.fill" : "terminal.fill").frame(width: 22).foregroundStyle(section.accent)
                                Text(p.name).font(.system(size: 13, weight: .semibold))
                                Text(p.cask ? "app" : "outil").font(.system(size: 10)).padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(Capsule().fill(.white.opacity(0.1)))
                                Spacer()
                                Text("\(p.installed) → \(p.current)").font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                                if vm.upgrading.contains(p.id) {
                                    ProgressView().controlSize(.small).frame(width: 90)
                                } else {
                                    Button("Mettre à jour") { vm.upgrade([p]) }.buttonStyle(PillButtonStyle()).frame(width: 110)
                                }
                            }
                            .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.05)))
                        }
                    }
                }
                .padding(16).glass(16)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("macOS", systemImage: "apple.logo").font(.system(size: 16, weight: .semibold))
                        Spacer()
                        if vm.checkingMac { ProgressView().controlSize(.small) }
                        Button("Rechercher") { vm.checkMac() }.buttonStyle(PillButtonStyle()).disabled(vm.checkingMac)
                        Button("Mise à jour de logiciels") { FS.open("x-apple.systempreferences:com.apple.Software-Update-Settings.extension") }
                            .buttonStyle(PillButtonStyle())
                    }
                    if let list = vm.macUpdates {
                        if list.isEmpty {
                            Text("macOS est à jour.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                        } else {
                            ForEach(list, id: \.self) { Text("• \($0)").font(.system(size: 12)) }
                        }
                    } else {
                        Text("Cliquez sur Rechercher pour interroger les serveurs d'Apple (environ 30 s).")
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                    }
                }
                .padding(16).glass(16)

                HStack {
                    Label("App Store", systemImage: "bag.fill").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Button("Ouvrir les mises à jour") { FS.open("macappstore://showUpdatesPage") }.buttonStyle(PillButtonStyle())
                }
                .padding(16).glass(16)
            }
        }
    }
}
