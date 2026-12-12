import SwiftUI

@MainActor
final class SmartCareVM: ObservableObject {
    @Published var phase: Phase = .intro
    @Published var status = ""
    @Published var junk: [CleanCategory] = []
    @Published var security: [SecurityCheck] = []
    @Published var threats: [LaunchItem] = []
    @Published var outdated: [OutdatedPackage] = []
    @Published var doClean = true
    @Published var doRAM = false
    @Published var doDNS = false
    @Published var showJunk = false
    @Published var freed: Int64 = 0
    @Published var summary: [String] = []
    @Published var failures: [String] = []

    var junkSize: Int64 { junk.selectedSize }

    func scan() {
        phase = .scanning
        Task {
            status = "Recherche des fichiers inutiles…"
            junk = await Task.detached(priority: .userInitiated) {
                JunkScanner.specs.filter(\.preselect).map { $0.category() }
            }.value
            status = "Vérification de la sécurité du système…"
            security = await Task.detached { SecurityScanner.run() }.value
            status = "Analyse des agents de lancement…"
            threats = await Task.detached { LaunchScanner.scan().filter { $0.status == .suspicious || $0.status == .missing } }.value
            if Brew.path != nil {
                status = "Recherche de mises à jour Homebrew…"
                outdated = await Task.detached { Brew.outdated() }.value
            }
            doRAM = SystemMonitor.shared.memFraction > 0.8
            phase = .results
        }
    }

    func run() {
        phase = .working
        Task {
            var lines: [String] = []
            var fails: [String] = []
            var total: Int64 = 0
            if doClean {
                status = "Nettoyage des fichiers inutiles…"
                let cats = junk
                let r = await Task.detached { Remover.remove(categories: cats) }.value
                total += r.freed
                fails += r.failed
                lines.append("\(Fmt.bytes(r.freed)) de fichiers inutiles supprimés")
            }
            let tasks = Maintenance.tasks.filter { (doRAM && $0.id == "ram") || (doDNS && $0.id == "dns") }
            if !tasks.isEmpty {
                status = "Exécution des tâches de maintenance…"
                let res = await Task.detached { Maintenance.run(tasks) }.value
                for t in tasks {
                    lines.append((res[t.id]?.ok == true ? "✓ " : "✗ ") + t.title)
                }
            }
            freed = total
            summary = lines
            failures = fails
            ActivityLog.shared.add("Analyse intelligente", lines.joined(separator: " · "), bytes: total)
            phase = .done
        }
    }

    func reset() { phase = .intro }
}

struct SmartCareView: View {
    @ObservedObject var vm: SmartCareVM
    @ObservedObject var cleanupVM: CleanupVM
    let navigate: (AppSection) -> Void
    @EnvironmentObject var monitor: SystemMonitor
    let section = AppSection.smart

    var body: some View {
        switch vm.phase {
        case .intro:
            HeroView(section: section,
                     subtitle: "Un seul clic pour l'entretien essentiel : nettoyage, sécurité, performances et mises à jour.",
                     features: [
                        Feature(icon: "bubbles.and.sparkles.fill", title: "Nettoyage rapide", detail: "Caches, journaux, corbeille"),
                        Feature(icon: "shield.lefthalf.filled", title: "Contrôle de sécurité", detail: "Pare-feu, FileVault, agents suspects"),
                        Feature(icon: "bolt.fill", title: "Optimisation", detail: "Mémoire, DNS et maintenance"),
                        Feature(icon: "arrow.down.app.fill", title: "Mises à jour", detail: "Apps Homebrew obsolètes"),
                     ],
                     action: vm.scan)
        case .scanning:
            ScanningView(section: section, title: "Analyse de votre Mac…", status: vm.status)
        case .results:
            results
        case .working:
            ScanningView(section: section, title: "Entretien en cours…", status: vm.status)
        case .done:
            DoneView(section: section, title: "Votre Mac est entretenu",
                     detail: vm.summary.joined(separator: "\n"), failures: vm.failures, onClose: vm.reset)
        }
    }

    private var results: some View {
        let secIssues = vm.security.filter { $0.ok == false }
        return VStack(spacing: 16) {
            ResultsHeader(title: "Résultats de l'analyse", subtitle: "Voici ce que nous recommandons", onBack: vm.reset)
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                    card(.cleanup, title: "Nettoyage", value: Fmt.bytes(vm.junkSize),
                         caption: "de fichiers inutiles à supprimer", toggle: $vm.doClean) {
                        Button("Voir le détail") { vm.showJunk = true }.buttonStyle(PillButtonStyle())
                    }
                    card(.protection, title: "Protection",
                         value: secIssues.isEmpty && vm.threats.isEmpty ? "Tout va bien" : "\(secIssues.count + vm.threats.count) point(s)",
                         caption: secIssues.isEmpty && vm.threats.isEmpty ? "Aucune menace ni faille détectée" :
                            (secIssues.map(\.title) + vm.threats.prefix(2).map { "Agent : \($0.label)" }).joined(separator: ", "),
                         toggle: nil) {
                        Button("Ouvrir Protection") { navigate(.protection) }.buttonStyle(PillButtonStyle())
                    }
                    card(.performance, title: "Performance", value: "RAM \(Fmt.percent(monitor.memFraction))",
                         caption: "\(Fmt.memory(monitor.memUsed)) utilisés sur \(Fmt.memory(monitor.memTotal))", toggle: nil) {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("Libérer la mémoire vive (mot de passe requis)", isOn: $vm.doRAM)
                            Toggle("Vider le cache DNS (mot de passe requis)", isOn: $vm.doDNS)
                        }.toggleStyle(.checkbox).font(.system(size: 12))
                    }
                    card(.applications, title: "Applications",
                         value: Brew.path == nil ? "Homebrew absent" : (vm.outdated.isEmpty ? "À jour" : "\(vm.outdated.count) mise(s) à jour"),
                         caption: vm.outdated.isEmpty ? "Toutes vos apps Homebrew sont à jour" : vm.outdated.prefix(4).map(\.name).joined(separator: ", "),
                         toggle: nil) {
                        Button("Gérer les apps") { navigate(.applications) }.buttonStyle(PillButtonStyle())
                    }
                }
            }
            BottomBar(summary: vm.doClean ? "\(Fmt.bytes(vm.junkSize)) à libérer" : "Entretien",
                      detail: "Les éléments cochés seront traités", actionTitle: "Exécuter",
                      accent: section.accent, disabled: !vm.doClean && !vm.doRAM && !vm.doDNS, action: vm.run)
        }
        .padding(22)
        .sheet(isPresented: $vm.showJunk) {
            VStack(spacing: 12) {
                ResultsHeader(title: "Fichiers inutiles", subtitle: "\(Fmt.bytes(vm.junkSize)) sélectionnés") {
                    Button("Fermer") { vm.showJunk = false }.buttonStyle(PillButtonStyle())
                }
                CategoryResultsView(categories: $vm.junk, accent: AppSection.cleanup.accent)
            }
            .padding(20)
            .frame(width: 900, height: 600)
            .background(AppBackground(section: .cleanup))
            .foregroundStyle(.white)
            .preferredColorScheme(.dark)
        }
    }

    private func card<A: View>(_ s: AppSection, title: String, value: String, caption: String,
                               toggle: Binding<Bool>?, @ViewBuilder actions: () -> A) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: s.icon).font(.system(size: 16, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .foregroundStyle(s.vivid)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.07)))
                Text(title).font(.system(size: 16, weight: .semibold))
                Spacer()
                if let toggle { Toggle("", isOn: toggle).toggleStyle(.switch).labelsHidden() }
            }
            Text(value).font(.system(size: 28, weight: .semibold, design: .rounded))
            Text(caption).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
            Spacer(minLength: 4)
            actions()
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 210, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(s.gradient.opacity(0.6)))
        .glass(20, opacity: 0.04)
    }
}
