import SwiftUI

@MainActor
final class CleanupVM: ObservableObject {
    @Published var phase: Phase = .intro
    @Published var status = ""
    @Published var categories: [CleanCategory] = []
    @Published var result = Remover.Result()
    @Published var confirm = false

    func scan() {
        phase = .scanning
        Task {
            var cats: [CleanCategory] = []
            for spec in JunkScanner.specs {
                status = "Analyse : \(spec.title)…"
                let cat = await Task.detached(priority: .userInitiated) { spec.category() }.value
                cats.append(cat)
            }
            categories = cats
            phase = .results
        }
    }

    func clean() {
        phase = .working
        status = "Suppression des fichiers inutiles…"
        let cats = categories
        Task {
            let r = await Task.detached(priority: .userInitiated) { Remover.remove(categories: cats) }.value
            result = r
            ActivityLog.shared.add("Nettoyage", "Fichiers inutiles supprimés (\(r.removed) éléments)", bytes: r.freed)
            phase = .done
        }
    }

    func reset() { phase = .intro; categories = [] }
}

struct CleanupView: View {
    @ObservedObject var vm: CleanupVM
    let section = AppSection.cleanup

    private var sensitiveTitle: String {
        let n = vm.categories.selectedSensitive.count
        return n == 0 ? "Nettoyer \(Fmt.bytes(vm.categories.selectedSize)) ?" : "⚠️ \(n) élément(s) sensible(s) sélectionné(s)"
    }

    private var sensitiveMessage: String {
        let sens = vm.categories.selectedSensitive
        if sens.isEmpty {
            return "Les caches, journaux et la corbeille sont supprimés définitivement. Fermez les applications ouvertes pour un meilleur résultat."
        }
        let list = sens.prefix(5).map { "• \($0.name) (\(Fmt.bytes($0.size)))\n  \($0.riskNote ?? "")" }.joined(separator: "\n")
        return "Ces éléments peuvent contenir des données difficiles à récupérer :\n\n\(list)\(sens.count > 5 ? "\n…" : "")\n\nLa suppression est définitive."
    }

    var body: some View {
        switch vm.phase {
        case .intro:
            HeroView(section: section,
                     subtitle: "Supprimez les fichiers inutiles pour récupérer de l'espace et garder un système fluide.",
                     features: [
                        Feature(icon: "archivebox.fill", title: "Caches & journaux", detail: "Fichiers temporaires des apps et du système"),
                        Feature(icon: "hammer.fill", title: "Déchets de développement", detail: "Xcode, npm, Gradle, Cargo…"),
                        Feature(icon: "paperclip", title: "Pièces jointes Mail", detail: "Fichiers téléchargés depuis Mail"),
                        Feature(icon: "trash.fill", title: "Corbeille", detail: "Videz-la en même temps"),
                     ],
                     action: vm.scan) {
                FDABanner().padding(.top, 6)
            }
        case .scanning:
            ScanningView(section: section, title: "Recherche des fichiers inutiles…", status: vm.status)
        case .results:
            VStack(spacing: 14) {
                ResultsHeader(title: "Fichiers inutiles", subtitle: "\(Fmt.bytes(vm.categories.total)) trouvés au total", onBack: vm.reset)
                CategoryResultsView(categories: $vm.categories, accent: section.accent)
                BottomBar(summary: "\(Fmt.bytes(vm.categories.selectedSize)) sélectionnés",
                          detail: "\(vm.categories.selectedCount) élément(s)" + (vm.categories.selectedSensitive.isEmpty ? "" : " · ⚠️ \(vm.categories.selectedSensitive.count) sensible(s)"),
                          actionTitle: "Nettoyer", accent: section.accent,
                          disabled: vm.categories.selectedCount == 0) { vm.confirm = true }
            }
            .padding(22)
            .alert(sensitiveTitle, isPresented: $vm.confirm) {
                Button("Annuler", role: .cancel) {}
                if !vm.categories.selectedSensitive.isEmpty {
                    Button("Exclure les éléments sensibles") { vm.categories.deselectSensitive(); vm.clean() }
                    Button("Tout supprimer quand même", role: .destructive) { vm.clean() }
                } else {
                    Button("Nettoyer", role: .destructive) { vm.clean() }
                }
            } message: {
                Text(sensitiveMessage)
            }
        case .working:
            ScanningView(section: section, title: "Nettoyage en cours…", status: vm.status)
        case .done:
            DoneView(section: section, title: "\(Fmt.bytes(vm.result.freed)) libérés",
                     detail: "\(vm.result.removed) élément(s) nettoyé(s). Votre Mac respire mieux.",
                     failures: vm.result.failed, onClose: vm.reset)
        }
    }
}
