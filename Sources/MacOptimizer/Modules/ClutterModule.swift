import SwiftUI

enum ClutterTab: Hashable { case large, duplicates, similar, downloads }

@MainActor
final class ClutterVM: ObservableObject {
    @Published var phase: Phase = .intro
    @Published var tab: ClutterTab = .large
    @Published var root: URL = FS.home
    @Published var threshold: Int64 = 50_000_000
    @Published var status = ""
    @Published var report = ClutterReport()
    @Published var selected: Set<String> = []
    @Published var result = Remover.Result()
    @Published var confirm = false
    @Published var sortLargeByDate = false
    private var progress = ScanProgress()
    private var sizes: [String: Int64] = [:]

    func scan() {
        phase = .scanning
        selected = []
        progress = ScanProgress()
        let p = progress, r = root, t = threshold
        let timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                let (n, path) = p.snapshot
                self?.status = "\(n) fichiers · \(FS.tilde(path))"
            }
        }
        Task {
            let rep = await Task.detached(priority: .userInitiated) { ClutterScanner.scan(root: r, largeThreshold: t, progress: p) }.value
            timer.invalidate()
            report = rep
            var s: [String: Int64] = [:]
            for i in rep.large + rep.downloads + rep.duplicates.flatMap(\.items) + rep.similar.flatMap(\.items) { s[i.id] = i.size }
            sizes = s
            autoSelectDuplicates()
            phase = .results
        }
    }

    func cancel() { progress.cancel() }

    func chooseRoot() { if let u = FS.chooseFolder(start: root) { root = u } }

    /// Keeps the oldest copy of each duplicate group.
    func autoSelectDuplicates() {
        for g in report.duplicates { for item in g.items.dropFirst() { selected.insert(item.id) } }
    }

    func toggle(_ id: String) { if selected.contains(id) { selected.remove(id) } else { selected.insert(id) } }

    var selectedSize: Int64 { selected.reduce(0) { $0 + (sizes[$1] ?? 0) } }

    func trashSelected() {
        let items = selected.map { CleanItem(url: URL(fileURLWithPath: $0), size: sizes[$0] ?? 0) }
        phase = .working
        status = "Déplacement vers la corbeille…"
        Task {
            let r = await Task.detached { Remover.remove(items, mode: .trash) }.value
            result = r
            ActivityLog.shared.add("Encombrement", "\(r.removed) fichier(s) placés dans la corbeille", bytes: r.freed)
            phase = .done
        }
    }

    func reset() {
        phase = .intro; report = ClutterReport(); selected = []
        DispatchQueue.main.async { Memory.relief() }
    }
}

struct ClutterView: View {
    @ObservedObject var vm: ClutterVM
    let section = AppSection.clutter

    var body: some View {
        switch vm.phase {
        case .intro:
            HeroView(section: section,
                     subtitle: "Triez vos fichiers et réduisez le désordre en quelques clics.",
                     features: [
                        Feature(icon: "doc.fill", title: "Gros fichiers", detail: "Les fichiers les plus volumineux"),
                        Feature(icon: "doc.on.doc.fill", title: "Doublons", detail: "Copies identiques au bit près"),
                        Feature(icon: "photo.on.rectangle.angled", title: "Images similaires", detail: "Rafales, retouches et captures proches"),
                        Feature(icon: "arrow.down.circle.fill", title: "Téléchargements", detail: "Ce qui s'accumule dans Téléchargements"),
                     ],
                     action: vm.scan) {
                VStack(alignment: .leading, spacing: 8) {
                    Button { vm.chooseRoot() } label: {
                        HStack {
                            Image(systemName: "folder.fill")
                            Text(vm.root == FS.home ? "Dossier personnel" : vm.root.lastPathComponent).font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 11))
                        }
                        .padding(10).frame(width: 320).glass(10).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Picker("Gros fichiers à partir de", selection: $vm.threshold) {
                        Text("10 Mo").tag(Int64(10_000_000))
                        Text("50 Mo").tag(Int64(50_000_000))
                        Text("100 Mo").tag(Int64(100_000_000))
                        Text("500 Mo").tag(Int64(500_000_000))
                    }.frame(width: 320).font(.system(size: 12))
                }.padding(.top, 6)
            }
        case .scanning:
            ScanningView(section: section, title: "Analyse de vos fichiers…", status: vm.status, onCancel: vm.cancel)
        case .working:
            ScanningView(section: section, title: "Nettoyage…", status: vm.status)
        case .done:
            DoneView(section: section, title: "\(Fmt.bytes(vm.result.freed)) dans la corbeille",
                     detail: "\(vm.result.removed) fichier(s) déplacé(s). Videz la corbeille pour libérer l'espace.",
                     failures: vm.result.failed, onClose: vm.reset)
        case .results:
            VStack(spacing: 14) {
                ResultsHeader(title: "Encombrement", subtitle: FS.tilde(vm.root.path), onBack: vm.reset)
                HStack {
                    TabBar(tabs: [(ClutterTab.large, "Gros fichiers (\(vm.report.large.count))", "doc.fill"),
                                  (.duplicates, "Doublons (\(vm.report.duplicates.count))", "doc.on.doc.fill"),
                                  (.similar, "Images similaires (\(vm.report.similar.count))", "photo.on.rectangle.angled"),
                                  (.downloads, "Téléchargements", "arrow.down.circle.fill")],
                           selection: $vm.tab, accent: section.accent)
                    Spacer()
                }
                Group {
                    switch vm.tab {
                    case .large: largeTab
                    case .duplicates: groupsTab(vm.report.duplicates, thumbnails: false)
                    case .similar: groupsTab(vm.report.similar, thumbnails: true)
                    case .downloads: downloadsTab
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                BottomBar(summary: "\(Fmt.bytes(vm.selectedSize)) sélectionnés", detail: "\(vm.selected.count) fichier(s) · placés dans la corbeille",
                          actionTitle: "Supprimer", accent: section.accent, disabled: vm.selected.isEmpty) { vm.confirm = true }
            }
            .padding(22)
            .alert("Placer \(vm.selected.count) fichier(s) dans la corbeille ?", isPresented: $vm.confirm) {
                Button("Annuler", role: .cancel) {}
                Button("Supprimer", role: .destructive) { vm.trashSelected() }
            } message: { Text("\(Fmt.bytes(vm.selectedSize)) au total. Vous pourrez les restaurer depuis la corbeille.") }
        }
    }

    private func list(_ items: [CleanItem]) -> some View {
        Group {
            if items.isEmpty {
                EmptyState(icon: "checkmark.circle", title: "Rien trouvé")
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(items) { item in
                            ItemRow(item: item, selected: vm.selected.contains(item.id), accent: section.accent, showDate: true) { vm.toggle(item.id) }
                        }
                    }.padding(8)
                }
            }
        }
        .glass(16)
    }

    private var largeTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $vm.sortLargeByDate) {
                Text("Par taille").tag(false)
                Text("Les plus anciens").tag(true)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 260)
            list(vm.sortLargeByDate ? vm.report.large.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) } : vm.report.large)
        }
    }

    private var downloadsTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(vm.report.downloads.count) éléments · \(Fmt.bytes(vm.report.downloads.reduce(0) { $0 + $1.size }))")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                Spacer()
                Button("Sélectionner > 30 jours") {
                    let limit = Date().addingTimeInterval(-30 * 86400)
                    for i in vm.report.downloads where (i.date ?? .distantFuture) < limit { vm.selected.insert(i.id) }
                }.buttonStyle(PillButtonStyle())
            }
            list(vm.report.downloads)
        }
    }

    private func groupsTab(_ groups: [FileGroup], thumbnails: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(thumbnails ? "Images visuellement proches. Gardez la meilleure, cochez les autres." :
                        "Fichiers strictement identiques. Par défaut, la copie la plus ancienne est conservée.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                Spacer()
                if !thumbnails {
                    Button("Sélection automatique") { vm.autoSelectDuplicates() }.buttonStyle(PillButtonStyle())
                }
                Button("Tout désélectionner") { for g in groups { for i in g.items { vm.selected.remove(i.id) } } }
                    .buttonStyle(PillButtonStyle())
            }
            if groups.isEmpty {
                EmptyState(icon: "checkmark.circle", title: thumbnails ? "Aucune image similaire" : "Aucun doublon").glass(16)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(groups) { g in
                            VStack(alignment: .leading, spacing: 6) {
                                Text("\(g.items.count) fichiers · \(Fmt.bytes(g.items.reduce(0) { $0 + $1.size }))")
                                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                                if thumbnails {
                                    ScrollView(.horizontal) {
                                        HStack(spacing: 10) {
                                            ForEach(g.items) { item in thumbCell(item) }
                                        }
                                    }
                                } else {
                                    ForEach(g.items) { item in
                                        ItemRow(item: item, selected: vm.selected.contains(item.id), accent: section.accent, showDate: true) { vm.toggle(item.id) }
                                    }
                                }
                            }
                            .padding(12).background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.05)))
                        }
                    }.padding(8)
                }.glass(16)
            }
        }
    }

    private func thumbCell(_ item: CleanItem) -> some View {
        let on = vm.selected.contains(item.id)
        return VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                ThumbnailView(url: item.url, size: 130)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? section.accent : .clear, lineWidth: 3))
                CheckMark(state: on ? .all : .none, accent: section.accent)
                    .background(Circle().fill(.black.opacity(0.5))).padding(6)
            }
            Text(item.url.lastPathComponent).font(.system(size: 10.5)).lineLimit(1).truncationMode(.middle).frame(width: 130)
            Text(Fmt.bytes(item.size)).font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
        }
        .contentShape(Rectangle())
        .onTapGesture { vm.toggle(item.id) }
        .contextMenu {
            Button("Afficher dans le Finder") { FS.reveal([item.url]) }
            Button("Ouvrir") { NSWorkspace.shared.open(item.url) }
        }
    }
}
