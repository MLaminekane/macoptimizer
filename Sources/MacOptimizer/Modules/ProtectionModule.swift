import SwiftUI

enum ProtectionTab: Hashable { case agents, privacy, security, permissions }

@MainActor
final class ProtectionVM: ObservableObject {
    @Published var phase: Phase = .intro
    @Published var status = ""
    @Published var tab: ProtectionTab = .agents
    @Published var agents: [LaunchItem] = []
    @Published var privacy: [CleanCategory] = []
    @Published var security: [SecurityCheck] = []
    @Published var onlyWarnings = true
    @Published var message: String?
    @Published var pendingRemoval: LaunchItem?
    @Published var confirmPrivacy = false
    @Published var runningBrowsers: [String] = []

    func scan() {
        phase = .scanning
        Task {
            status = "Analyse des agents et démons de lancement…"
            agents = await Task.detached(priority: .userInitiated) { LaunchScanner.scan() }.value
            status = "Recherche des traces de confidentialité…"
            privacy = await Task.detached { PrivacyScanner.scan() }.value
            status = "Vérification des protections macOS…"
            security = await Task.detached { SecurityScanner.run() }.value
            runningBrowsers = PrivacyScanner.runningBrowsers()
            tab = agents.contains { $0.status == .suspicious } ? .agents : (security.contains { $0.ok == false } ? .security : .agents)
            phase = .results
        }
    }

    func remove(_ item: LaunchItem) {
        Task {
            let r = await Task.detached { LaunchScanner.remove(item) }.value
            if r.ok {
                agents.removeAll { $0.id == item.id }
                ActivityLog.shared.add("Protection", "Agent supprimé : \(item.label)")
                message = "« \(item.label) » a été désactivé et placé dans la corbeille."
            } else {
                message = "Échec : \(r.combined)"
            }
        }
    }

    func cleanPrivacy() {
        runningBrowsers = PrivacyScanner.runningBrowsers()
        let cats = privacy
        Task {
            let r = await Task.detached { Remover.remove(categories: cats) }.value
            ActivityLog.shared.add("Protection", "Traces de confidentialité effacées (\(r.removed) éléments)", bytes: r.freed)
            message = "\(r.removed) trace(s) effacée(s)" + (r.failed.isEmpty ? "." : ", \(r.failed.count) échec(s).")
            privacy = await Task.detached { PrivacyScanner.scan() }.value
        }
    }

    func reset() { phase = .intro }
}

struct ProtectionView: View {
    @ObservedObject var vm: ProtectionVM
    let section = AppSection.protection

    var body: some View {
        switch vm.phase {
        case .intro:
            HeroView(section: section,
                     subtitle: "Inspectez votre Mac à la recherche de logiciels indésirables, de traces privées et de réglages de sécurité faibles.",
                     features: [
                        Feature(icon: "ladybug.fill", title: "Logiciels indésirables", detail: "Agents de lancement suspects, orphelins ou non signés"),
                        Feature(icon: "hand.raised.fill", title: "Confidentialité", detail: "Historique, cookies, éléments récents"),
                        Feature(icon: "lock.shield.fill", title: "Sécurité du système", detail: "Gatekeeper, SIP, FileVault, coupe-feu"),
                        Feature(icon: "key.fill", title: "Autorisations des apps", detail: "Caméra, micro, écran, accessibilité"),
                     ],
                     action: vm.scan)
        case .scanning, .working:
            ScanningView(section: section, title: "Analyse de la sécurité…", status: vm.status)
        case .results, .done:
            VStack(spacing: 14) {
                ResultsHeader(title: "Protection", subtitle: subtitle, onBack: vm.reset) {
                    Button { vm.scan() } label: { Label("Réanalyser", systemImage: "arrow.clockwise") }
                        .buttonStyle(PillButtonStyle())
                }
                HStack {
                    TabBar(tabs: [(ProtectionTab.agents, "Agents & démons", "ladybug.fill"),
                                  (.privacy, "Confidentialité", "hand.raised.fill"),
                                  (.security, "Sécurité", "lock.shield.fill"),
                                  (.permissions, "Autorisations", "key.fill")],
                           selection: $vm.tab, accent: section.accent)
                    Spacer()
                }
                Group {
                    switch vm.tab {
                    case .agents: agentsTab
                    case .privacy: privacyTab
                    case .security: securityTab
                    case .permissions: permissionsTab
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(22)
            .alert(item: Binding(get: { vm.message.map { MessageBox(text: $0) } }, set: { _ in vm.message = nil })) { m in
                Alert(title: Text(m.text))
            }
        }
    }

    private var subtitle: String {
        let suspicious = vm.agents.filter { $0.status == .suspicious }.count
        let issues = vm.security.filter { $0.ok == false }.count
        if suspicious == 0 && issues == 0 { return "Aucune menace détectée" }
        return "\(suspicious) élément(s) suspect(s) · \(issues) réglage(s) de sécurité à revoir"
    }

    // MARK: Agents

    private var agentsTab: some View {
        let list = vm.onlyWarnings ? vm.agents.filter { $0.status.isWarning } : vm.agents
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Analyse heuristique des programmes lancés automatiquement. Ce n'est pas un antivirus complet : XProtect d'Apple reste actif en arrière-plan.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                Spacer()
                Toggle("Seulement les éléments à risque", isOn: $vm.onlyWarnings).toggleStyle(.switch).font(.system(size: 12))
            }
            if list.isEmpty {
                EmptyState(icon: "checkmark.shield.fill", title: "Aucun élément à risque",
                           detail: "\(vm.agents.count) agents et démons analysés, tous signés et à leur place.")
                    .glass(16)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(list) { item in LaunchItemRow(item: item, accent: section.accent, onRemove: { vm.pendingRemoval = item }) }
                    }.padding(8)
                }
                .glass(16)
            }
        }
        .alert("Supprimer cet agent ?", isPresented: Binding(get: { vm.pendingRemoval != nil }, set: { if !$0 { vm.pendingRemoval = nil } })) {
            Button("Annuler", role: .cancel) {}
            Button("Supprimer", role: .destructive) { if let i = vm.pendingRemoval { vm.remove(i) } }
        } message: {
            Text("« \(vm.pendingRemoval?.label ?? "") » sera arrêté et son fichier de configuration placé dans la corbeille.")
        }
    }

    // MARK: Privacy

    private var privacyTab: some View {
        VStack(spacing: 10) {
            if !vm.runningBrowsers.isEmpty {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text("Navigateur(s) ouvert(s) : \(vm.runningBrowsers.joined(separator: ", ")). Quittez-les avant d'effacer leurs données.")
                        .font(.system(size: 12))
                    Spacer()
                    Button("Actualiser") { vm.runningBrowsers = PrivacyScanner.runningBrowsers() }.buttonStyle(PillButtonStyle())
                }.padding(10).glass(10)
            }
            if vm.privacy.isEmpty {
                EmptyState(icon: "hand.raised.fill", title: "Aucune trace trouvée",
                           detail: FS.hasFullDiskAccess ? nil : "Accordez l'accès complet au disque pour analyser Safari.").glass(16)
            } else {
                CategoryResultsView(categories: $vm.privacy, accent: section.accent)
                BottomBar(summary: "\(vm.privacy.selectedCount) élément(s) sélectionné(s)",
                          detail: "Effacement définitif", actionTitle: "Effacer",
                          accent: section.accent, disabled: vm.privacy.selectedCount == 0) { vm.confirmPrivacy = true }
            }
        }
        .alert("Effacer les traces sélectionnées ?", isPresented: $vm.confirmPrivacy) {
            Button("Annuler", role: .cancel) {}
            Button("Effacer", role: .destructive) { vm.cleanPrivacy() }
        } message: {
            Text("Vous serez déconnecté des sites dont les cookies sont supprimés. Cette action est irréversible.")
        }
    }

    // MARK: Security

    private var securityTab: some View {
        ScrollView {
            VStack(spacing: 8) {
                ForEach(vm.security) { c in
                    HStack(spacing: 14) {
                        Image(systemName: c.ok == true ? "checkmark.circle.fill" : (c.ok == false ? "exclamationmark.triangle.fill" : "questionmark.circle"))
                            .font(.system(size: 22))
                            .foregroundStyle(c.ok == true ? Color.green : (c.ok == false ? Color.yellow : Color.gray))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.title).font(.system(size: 14, weight: .semibold))
                            Text(c.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                        }
                        Spacer()
                        if c.ok == false, let t = c.fixTitle, let u = c.fixURL {
                            Button(t) { FS.open(u) }.buttonStyle(PillButtonStyle(color: section.accent.opacity(0.6)))
                        }
                    }
                    .padding(14).glass(14)
                }
            }
        }
    }

    // MARK: Permissions

    private var permissionsTab: some View {
        let panes: [(String, String, String)] = [
            ("Caméra", "camera.fill", "Privacy_Camera"),
            ("Microphone", "mic.fill", "Privacy_Microphone"),
            ("Enregistrement de l'écran", "rectangle.dashed.badge.record", "Privacy_ScreenCapture"),
            ("Accessibilité", "accessibility", "Privacy_Accessibility"),
            ("Accès complet au disque", "externaldrive.fill", "Privacy_AllFiles"),
            ("Surveillance de l'entrée", "keyboard.fill", "Privacy_ListenEvent"),
            ("Service de localisation", "location.fill", "Privacy_LocationServices"),
            ("Automatisation", "gearshape.2.fill", "Privacy_Automation"),
            ("Contacts", "person.crop.circle.fill", "Privacy_Contacts"),
            ("Photos", "photo.fill", "Privacy_Photos"),
            ("Calendriers", "calendar", "Privacy_Calendars"),
            ("Fichiers et dossiers", "folder.fill", "Privacy_FilesAndFolders"),
        ]
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("macOS ne permet pas aux apps tierces de modifier ces autorisations. Cliquez sur une catégorie pour vérifier et retirer les accès dans les Réglages Système.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                    ForEach(panes, id: \.2) { p in
                        Button {
                            FS.open("x-apple.systempreferences:com.apple.preference.security?\(p.2)")
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: p.1).font(.system(size: 16)).frame(width: 36, height: 36)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(section.accent.opacity(0.5)))
                                Text(p.0).font(.system(size: 13, weight: .semibold))
                                Spacer()
                                Image(systemName: "arrow.up.right").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                            }
                            .padding(12).glass(14).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

struct MessageBox: Identifiable {
    let id = UUID()
    let text: String
}

struct LaunchItemRow: View {
    let item: LaunchItem
    let accent: Color
    var toggle: ((Bool) -> Void)? = nil
    var onRemove: (() -> Void)? = nil

    init(item: LaunchItem, accent: Color, toggle: ((Bool) -> Void)? = nil, onRemove: (() -> Void)? = nil) {
        self.item = item
        self.accent = accent
        self.toggle = toggle
        self.onRemove = onRemove
    }

    var badgeColor: Color {
        switch item.status {
        case .suspicious: .red
        case .missing: .orange
        case .unsigned: .yellow
        case .signed: .green
        case .apple: .gray
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let p = item.program, let app = appBundle(p) {
                FileIcon(url: app, size: 30)
            } else {
                Image(systemName: "gearshape.fill").font(.system(size: 18)).frame(width: 30, height: 30)
                    .foregroundStyle(.white.opacity(0.6))
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(item.label).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(item.status.label).font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(badgeColor.opacity(0.3)))
                        .foregroundStyle(badgeColor)
                    Text(item.domain.rawValue).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                    if item.loaded { Text("● actif").font(.system(size: 10)).foregroundStyle(.green.opacity(0.8)) }
                }
                Text(item.program ?? "—").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1).truncationMode(.middle)
                if let s = item.signer { Text("Signé par : \(s)").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)) }
                if !item.reasons.isEmpty {
                    Text(item.reasons.joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(badgeColor.opacity(0.9))
                }
            }
            Spacer()
            HStack(spacing: 8) {
                Button { FS.reveal([item.plist]) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(PillButtonStyle()).help("Afficher le fichier de configuration")
                if let toggle {
                    Toggle("", isOn: Binding(get: { !item.disabled }, set: { toggle($0) }))
                        .toggleStyle(.switch).labelsHidden().help(item.disabled ? "Désactivé" : "Activé")
                }
                if let onRemove {
                    Button("Supprimer", action: onRemove).buttonStyle(PillButtonStyle(color: Color.red.opacity(0.45)))
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.05)))
    }

    private func appBundle(_ path: String) -> URL? {
        guard let r = path.range(of: ".app/") else { return nil }
        return URL(fileURLWithPath: String(path[..<r.lowerBound]) + ".app")
    }
}
