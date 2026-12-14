# MacOptimizer

**English** · [Français](README.fr.md)

A native macOS maintenance utility (SwiftUI) with no dependencies.

> [!WARNING]
> MacOptimizer deletes files, some of them permanently (caches, logs, AI models, project dependencies, Docker objects). **Make a Time Machine backup before your first run** and review what is selected before you confirm. The software is provided "as is", without warranty, and you use it at your own risk (see [LICENSE](LICENSE)).

## Build and run
```bash
./build.sh                       # builds, signs and installs into /Applications
open build/MacOptimizer.app
```
Requires macOS 14+ and the Command Line Tools (Xcode is not needed).
`./build.sh --no-install` builds without touching `/Applications`.

## Modules
| Module | What it actually does |
|---|---|
| Smart Scan | Quick cleanup + security status + RAM/DNS + Homebrew updates |
| Cleanup | Caches, logs, Xcode, developer caches, incomplete downloads, .ipsw files, iOS backups, Mail attachments, Trash |
| Protection | Audit of LaunchAgents/Daemons (signature, orphans, suspicious locations, known adware), browser history/cookie clearing, Gatekeeper/SIP/FileVault/firewall status, shortcuts to privacy permissions |
| Performance | Maintenance tasks (free RAM, flush DNS, reindex Spotlight, rebuild Launch Services, fonts, Quick Look, Time Machine snapshots…), login items, background services (enable/disable), processes (quit/force quit) |
| Applications | Full uninstaller (app + related files), app reset, leftovers of deleted apps, Homebrew/macOS/App Store updates |
| Clutter | Large files, duplicates (SHA-256), similar images (perceptual hash), Downloads |
| Space Map | Bubble map of the disk or a folder (parallel getattrlistbulk scan), delete in place |
| Development | AI models (Hugging Face, Ollama, LM Studio) one by one, with shared and orphaned files; dependencies and build output of inactive projects (node_modules, target, .build, .venv, Pods…); Docker (images, stopped containers, volumes, build cache) |
| Monitor | CPU, RAM, swap, disk, network, battery (health, cycles) + menu bar icon |
| Activity | History of every action and of the space freed |

## Automation (Settings › Automation)
- **Automatic cleanup** daily, weekly or monthly: only caches and logs rated "Safe", skipping open apps, never asking for a password.
- **Low disk space alert**: a notification below a chosen threshold (at most once a day).
- Runs through a launchd agent (`~/Library/LaunchAgents/com.macoptimizer.agent.plist`) that starts `MacOptimizer --agent` every hour. It is removed when both options are turned off.

## Safety
- Personal files, apps and leftovers go **to the Trash** (recoverable).
- Only caches, logs, privacy traces and the Trash itself are deleted permanently.
- System actions ask for Touch ID (if enabled) or your password through the standard macOS prompt.
- AI models, project dependencies and Docker objects are deleted permanently, after confirmation. Docker volumes and real models are never selected automatically.
- Grant **Full Disk Access** (Settings > Privacy) so Mail, Safari and the Trash can be scanned.
  `build.sh` signs with the local certificate "MacOptimizer Local Signing" when it exists, so permissions survive rebuilds; otherwise it signs ad hoc and permissions must be granted again after each build. Relaunch the app after granting access.

## Diagnostics (read-only)
```bash
build/MacOptimizer.app/Contents/MacOS/MacOptimizer --selftest
```

## Disclaimer
MacOptimizer is an independent project, not affiliated with Apple or with the maker of any other cleanup utility. It modifies and deletes files on your Mac: back up your data before using it. The software is provided "as is", without warranty of any kind; the authors are not liable for any data loss or other damage arising from its use.

## License
Released under the MIT License. See [LICENSE](LICENSE).
