# MacOptimizer

Utilitaire d'entretien macOS natif (SwiftUI), sans dépendance.

## Construire et lancer
```bash
./build.sh                       # compile, signe et installe dans /Applications
open build/MacOptimizer.app
cp -R build/MacOptimizer.app /Applications/   # optionnel
```
Requiert macOS 14+ et les Command Line Tools (Xcode n'est pas nécessaire).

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
  `build.sh` signe avec le certificat local « MacOptimizer Local Signing » : les autorisations survivent aux reconstructions. Relancez l’app après avoir accordé l’accès.

## Diagnostic (lecture seule)
```bash
build/MacOptimizer.app/Contents/MacOS/MacOptimizer --selftest
```

## Licence
Distribué sous licence MIT. Voir [LICENSE](LICENSE).
