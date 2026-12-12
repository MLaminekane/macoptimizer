import SwiftUI
import AppKit

@MainActor
final class SettingsVM: ObservableObject {
    @Published var touchIDEnabled = Privileged.touchIDEnabled
    @Published var busy = false
    @Published var error: String?
    let touchIDAvailable = Privileged.touchIDAvailable

    // Automation
    @Published var autoClean = AutoClean.cleanEnabled
    @Published var autoDays = AutoClean.intervalDays
    @Published var lowDisk = AutoClean.alertEnabled
    @Published var thresholdGB = AutoClean.thresholdGB
    @Published var lastClean = AutoClean.lastClean
    @Published var lastFreed = AutoClean.lastFreed
    @Published var running = false
    @Published var agentError: String?

    func setAuto(clean: Bool? = nil, days: Int? = nil, alert: Bool? = nil, threshold: Int? = nil) {
        let d = UserDefaults.standard
        if let clean { autoClean = clean; d.set(clean, forKey: AutoClean.Key.clean) }
        if let days { autoDays = days; d.set(days, forKey: AutoClean.Key.days) }
        if let alert { lowDisk = alert; d.set(alert, forKey: AutoClean.Key.alert) }
        if let threshold { thresholdGB = threshold; d.set(threshold, forKey: AutoClean.Key.threshold) }
        if clean == true || alert == true { AutoClean.requestNotificationPermission() }
        // Mark "cleaned now" when switching on, so the first run follows the interval.
        if clean == true && AutoClean.lastClean == nil { d.set(Date(), forKey: AutoClean.Key.lastClean); lastClean = Date() }
        agentError = AutoClean.syncAgent() ? nil : "Impossible d'installer l'agent en arrière-plan."
    }

    func runNow() {
        running = true
        Task {
            let r = await Task.detached { AutoClean.cleanSafe() }.value
            AutoClean.record(r)
            lastClean = AutoClean.lastClean
            lastFreed = r.freed
            running = false
        }
    }

    func setTouchID(_ on: Bool) {
        busy = true
        error = nil
        Task {
            let r = await Task.detached { Privileged.setTouchID(enabled: on) }.value
            touchIDEnabled = Privileged.touchIDEnabled
            busy = false
            if !r.ok && !r.err.contains("-128") { error = r.combined }
            if r.ok { ActivityLog.shared.add("Réglages", on ? "Touch ID activé pour les actions administrateur" : "Touch ID désactivé pour les actions administrateur") }
        }
    }

    /// Offers Touch ID once, the first time the app runs on a Mac that supports it.
    static func offerTouchIDIfNeeded() {
        let key = "touchIDOffered"
        guard Privileged.touchIDAvailable, !Privileged.touchIDEnabled,
              !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let alert = NSAlert()
        alert.messageText = "Utiliser Touch ID pour les actions administrateur ?"
        alert.informativeText = "Supprimer des fichiers système, vider le DNS ou libérer la RAM demande les droits administrateur. Avec Touch ID, une empreinte suffit au lieu du mot de passe.\n\nMacOptimizer active pour cela le réglage officiel d'Apple (/etc/pam.d/sudo_local). Votre mot de passe est demandé une seule fois."
        alert.addButton(withTitle: "Activer Touch ID")
        alert.addButton(withTitle: "Plus tard")
        if alert.runModal() == .alertFirstButtonReturn {
            Task.detached {
                let r = Privileged.setTouchID(enabled: true)
                if r.ok { await MainActor.run { ActivityLog.shared.add("Réglages", "Touch ID activé pour les actions administrateur") } }
            }
        }
    }
}

struct SettingsView: View {
    @StateObject private var vm = SettingsVM()

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { vm.touchIDEnabled }, set: { vm.setTouchID($0) })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Touch ID pour les actions administrateur")
                        Text(vm.touchIDAvailable
                             ? "Une empreinte au lieu du mot de passe pour les fichiers protégés et la maintenance. Valable environ 5 minutes."
                             : "Touch ID n'est pas disponible sur ce Mac (ou aucune empreinte n'est enregistrée).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(!vm.touchIDAvailable || vm.busy)
                if let e = vm.error { Text(e).font(.caption).foregroundStyle(.red) }
            } header: { Text("Sécurité") }

            Section {
                Toggle(isOn: Binding(get: { vm.autoClean }, set: { vm.setAuto(clean: $0) })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Nettoyage automatique")
                        Text("Vide en arrière-plan les caches et journaux classés « Sûr ». Ignore les apps ouvertes et ne demande jamais de mot de passe.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if vm.autoClean {
                    Picker("Fréquence", selection: Binding(get: { vm.autoDays }, set: { vm.setAuto(days: $0) })) {
                        Text("Chaque jour").tag(1)
                        Text("Chaque semaine").tag(7)
                        Text("Chaque mois").tag(30)
                    }
                    HStack {
                        Text(vm.lastClean.map { "Dernier nettoyage : \(Fmt.dateTime($0))" + (vm.lastFreed > 0 ? " · \(Fmt.bytes(vm.lastFreed)) libérés" : "") } ?? "Jamais exécuté")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if vm.running { ProgressView().controlSize(.small) }
                        Button("Lancer maintenant") { vm.runNow() }.disabled(vm.running)
                    }
                }
                Toggle(isOn: Binding(get: { vm.lowDisk }, set: { vm.setAuto(alert: $0) })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Alerte d'espace disque faible")
                        Text("Une notification quand l'espace libre passe sous le seuil (au plus une par jour).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if vm.lowDisk {
                    Picker("Seuil", selection: Binding(get: { vm.thresholdGB }, set: { vm.setAuto(threshold: $0) })) {
                        ForEach([10, 20, 30, 50, 100], id: \.self) { Text("\($0) Go").tag($0) }
                    }
                    Text("Espace libre actuel : \(Fmt.bytes(AutoClean.freeSpace))").font(.caption).foregroundStyle(.secondary)
                }
                if let e = vm.agentError { Text(e).font(.caption).foregroundStyle(.red) }
            } header: { Text("Automatisation") }

            Section {
                permissionRow("Accès complet au disque", "Analyser Mail, Safari, la corbeille et les données protégées.",
                              status: FS.hasFullDiskAccess) { FS.openFullDiskAccessSettings() }
                permissionRow("Gestion des apps", "Désinstaller et mettre à jour d'autres applications.",
                              status: nil) { FS.openAppManagementSettings() }
                permissionRow("Automatisation", "Gérer les éléments d'ouverture et vider la corbeille via le Finder.",
                              status: nil) { FS.openAutomationSettings() }
                HStack {
                    Text("Après avoir activé un accès, relancez l'app.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Relancer MacOptimizer") { FS.relaunch() }
                }
            } header: { Text("Autorisations macOS") }
        }
        .formStyle(.grouped)
        .frame(width: 580, height: 660)
    }

    private func permissionRow(_ title: String, _ detail: String, status: Bool?, open: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let status {
                Text(status ? "Autorisé" : "À activer").font(.caption.weight(.semibold))
                    .foregroundStyle(status ? .green : .orange)
            }
            Button("Ouvrir", action: open)
        }
    }
}
