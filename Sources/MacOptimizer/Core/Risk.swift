import SwiftUI

/// How much the user could lose by removing an item.
enum Risk: Int, Comparable {
    case safe = 0, caution, sensitive

    static func < (a: Risk, b: Risk) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .safe: "Sûr"
        case .caution: "Prudence"
        case .sensitive: "Sensible"
        }
    }

    var color: Color {
        switch self {
        case .safe: Color(hex: 0x4ADE9B)
        case .caution: Color(hex: 0xFFC15E)
        case .sensitive: Color(hex: 0xFF6B7A)
        }
    }

    var icon: String {
        switch self {
        case .safe: "checkmark.shield.fill"
        case .caution: "exclamationmark.circle.fill"
        case .sensitive: "exclamationmark.triangle.fill"
        }
    }

    var summary: String {
        switch self {
        case .safe: "Recréé automatiquement, aucune perte."
        case .caution: "Sans danger pour le système, mais avec un inconvénient (retéléchargement, déconnexion…)."
        case .sensitive: "Peut faire perdre des données difficiles à récupérer. Jamais coché automatiquement."
        }
    }
}

enum RiskAssessor {
    static let gb: Int64 = 1_000_000_000

    /// Locations holding downloaded AI models (large and slow to re-download).
    static let aiModelMarkers = [
        "/.cache/huggingface", "/.ollama", "/.lmstudio", "/.cache/lm-studio", "/.cache/torch",
        "/.cache/whisper", "/.cache/gpt4all", "/.cache/llama", "/application support/nomic.ai",
        "/application support/jan", "/caches/llama", "/.cache/mlx", "/.cache/modelscope",
    ]

    static func assess(_ item: CleanItem, category: String) -> CleanItem {
        var it = item
        guard it.risk == .safe, it.riskNote == nil else { return it }
        (it.risk, it.riskNote) = rule(it, category: category)
        return it
    }

    static func assess(_ items: [CleanItem], category: String) -> [CleanItem] {
        items.map { assess($0, category: category) }
    }

    private static func rule(_ it: CleanItem, category: String) -> (Risk, String?) {
        let path = it.url.path.lowercased()
        let size = Fmt.bytes(it.size)

        if aiModelMarkers.contains(where: { path.contains($0) }) {
            return (.sensitive, "Modèles d'IA téléchargés (\(size)) : il faudra tout retélécharger, et les apps d'IA locales ne fonctionneront plus hors ligne d'ici là.")
        }

        switch category {
        case "caches":
            if it.size > 5 * gb {
                return (.caution, "Cache très volumineux (\(size)) : il sera reconstruit, ce qui peut prendre du temps et de la bande passante.")
            }
            return (.safe, "Recréé automatiquement par l'application.")
        case "logs", "broken", "ios", "recents", "quarantine":
            return (.safe, nil)
        case "xcode":
            if path.contains("devicesupport") {
                return (.caution, "Régénéré à la prochaine connexion d'un appareil (plusieurs minutes).")
            }
            return (.safe, "Régénéré au prochain build.")
        case "dev":
            if path.contains("pnpm/store") {
                return (.caution, "Les projets existants continuent de fonctionner, mais l'espace n'est libéré qu'une fois leurs node_modules supprimés.")
            }
            if it.size < 50_000_000 { return (.safe, "Petit cache d'outil, recréé automatiquement.") }
            return (.caution, "Paquets retéléchargés au prochain install/build (\(size)) ; les builds hors ligne échoueront en attendant.")
        case "backups":
            return (.sensitive, "Peut être la seule sauvegarde de votre iPhone/iPad. Vérifiez qu'une sauvegarde iCloud récente existe.")
        case "mail":
            return (.caution, "Les pièces jointes restent sur le serveur (sauf comptes POP : elles seraient perdues).")
        case "trash":
            return (.caution, "Suppression définitive, impossible à annuler.")
        case "shell":
            return (.caution, "L'historique de vos commandes sera perdu définitivement.")
        case "app-related", _ where category.hasPrefix("left-"):
            let isLeftover = category.hasPrefix("left-")
            if path.contains("/containers/") || path.contains("/group containers/") || path.contains("/application support/") {
                if isLeftover && it.size < 20_000_000 {
                    return (.caution, "Probablement un reste d'app désinstallée.")
                }
                return (.sensitive, isLeftover
                        ? "Données d'application (\(size)) : peut contenir des documents ou bases de données. Vérifiez que l'app n'est vraiment plus utilisée."
                        : "Données de l'app (documents, bases, comptes). Perdues si vous la réinstallez plus tard.")
            }
            if path.contains("/preferences/") {
                return (.caution, "Réglages de l'app : ils repartiront à zéro.")
            }
            if path.contains("/launchagents/") || path.contains("/launchdaemons/") || path.contains("privilegedhelpertools") {
                return (.caution, "Service lancé en arrière-plan par l'app.")
            }
            return (.safe, nil)
        default:
            if category.hasSuffix("-history") {
                return (.caution, "Historique de navigation et suggestions de sites perdus.")
            }
            if category.contains("cookies") || category == "firefox" {
                return (.caution, "Vous serez déconnecté de tous les sites.")
            }
            return (.safe, nil)
        }
    }
}
