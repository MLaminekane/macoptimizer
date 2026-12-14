# MacOptimizer

[English](README.md) · **Français**

Utilitaire d'entretien macOS natif (SwiftUI), sans dépendance.

> [!WARNING]
> MacOptimizer supprime des fichiers, dont certains définitivement (caches, journaux, modèles d'IA, dépendances de projets, objets Docker). **Faites une sauvegarde Time Machine avant la première utilisation** et vérifiez ce qui est coché avant de valider. Le logiciel est fourni « tel quel », sans garantie, et vous l'utilisez à vos propres risques (voir [LICENSE](LICENSE)).

## Construire et lancer
```bash
./build.sh                       # compile, signe et installe dans /Applications
open build/MacOptimizer.app
```
Requiert macOS 14+ et les Command Line Tools (Xcode n'est pas nécessaire).
`./build.sh --no-install` compile sans toucher à `/Applications`.

## Modules
| Module | Ce qu'il fait réellement |
|---|---|
| Analyse intelligente | Nettoyage rapide + état de sécurité + RAM/DNS + mises à jour Homebrew |
| Nettoyage | Caches, journaux, Xcode, caches dev, téléchargements incomplets, .ipsw, sauvegardes iOS, pièces jointes Mail, corbeille |
| Protection | Audit des LaunchAgents/Daemons (signature, orphelins, emplacements suspects, adwares connus), effacement de l'historique/cookies des navigateurs, état Gatekeeper/SIP/FileVault/coupe-feu, accès rapides aux autorisations |
| Performance | Tâches de maintenance (purge RAM, DNS, Spotlight, Launch Services, polices, Quick Look, snapshots TM…), éléments d'ouverture, services en arrière-plan (activer/désactiver), processus (quitter/forcer) |
| Applications | Désinstallateur complet (app + fichiers associés), réinitialisation, restes d'apps supprimées, mises à jour Homebrew/macOS/App Store |
| Encombrement | Gros fichiers, doublons (SHA-256), images similaires (hash perceptuel), Téléchargements |
| Carte de l'espace | Carte en bulles du disque ou d'un dossier (scan parallèle getattrlistbulk), suppression directe |
| Développement | Modèles d'IA (Hugging Face, Ollama, LM Studio) un par un, avec fichiers partagés et orphelins ; dépendances et fichiers de build des projets inactifs (node_modules, target, .build, .venv, Pods…) ; Docker (images, conteneurs arrêtés, volumes, cache de build) |
| Moniteur | CPU, RAM, swap, disque, réseau, batterie (santé, cycles) + icône dans la barre des menus |
| Activité | Historique de toutes les actions et de l'espace libéré |

## Automatisation (Réglages › Automatisation)
- **Nettoyage automatique** quotidien, hebdomadaire ou mensuel : uniquement les caches et journaux classés « Sûr », sans les apps ouvertes, sans jamais demander de mot de passe.
- **Alerte d'espace disque faible** : notification sous un seuil choisi (au plus une par jour).
- Mis en œuvre par un agent launchd (`~/Library/LaunchAgents/com.macoptimizer.agent.plist`) qui lance `MacOptimizer --agent` toutes les heures. Il est retiré quand les deux options sont désactivées.

## Sécurité
- Les fichiers personnels, apps et restes vont **à la corbeille** (récupérables).
- Seuls les caches, journaux, traces de confidentialité et la corbeille sont supprimés définitivement.
- Les actions système demandent Touch ID (si activé) ou le mot de passe via l'invite standard de macOS.
- Les modèles d'IA, dépendances de projets et objets Docker sont supprimés définitivement, après confirmation. Les volumes Docker et les vrais modèles ne sont jamais cochés automatiquement.
- Accordez l'**accès complet au disque** (Réglages > Confidentialité) pour analyser Mail, Safari et la corbeille.
  `build.sh` signe avec le certificat local « MacOptimizer Local Signing » s'il existe, pour que les autorisations survivent aux reconstructions ; sinon il signe en ad hoc et les autorisations sont à redonner après chaque build. Relancez l’app après avoir accordé l’accès.

## Diagnostic (lecture seule)
```bash
build/MacOptimizer.app/Contents/MacOS/MacOptimizer --selftest
```

## Avertissement
MacOptimizer est un projet indépendant, sans lien avec Apple ni avec l'éditeur d'un autre utilitaire de nettoyage. Il modifie et supprime des fichiers sur votre Mac : sauvegardez vos données avant de l'utiliser. Le logiciel est fourni « tel quel », sans garantie d'aucune sorte ; les auteurs ne peuvent être tenus responsables d'une perte de données ou de tout autre dommage lié à son utilisation.

## Licence
Distribué sous licence MIT. Voir [LICENSE](LICENSE).
