import SwiftUI
import AppKit

@MainActor
final class SpaceLensVM: ObservableObject {
    @Published var phase: Phase = .intro
    @Published var target: URL = URL(fileURLWithPath: "/")
    @Published var status = ""
    @Published var scanned = 0
    @Published var root: SpaceNode?
    @Published var current: SpaceNode?
    @Published var hovered: UUID?
    @Published var selected: [UUID: SpaceNode] = [:]
    @Published var confirm = false
    @Published var message: String?
    @Published var elapsed: TimeInterval = 0
    private var back: [SpaceNode] = []
    private var forward: [SpaceNode] = []
    private var progress = ScanProgress()

    func scan() {
        phase = .scanning
        selected = [:]
        back = []; forward = []
        root = nil; current = nil  // drop the previous tree before building a new one
        progress = ScanProgress()
        let p = progress, t = target, start = Date()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                let (n, path) = p.snapshot
                self?.scanned = n
                self?.status = "\(n.formatted()) éléments · \(FS.tilde(path))"
            }
        }
        Task {
            let node = await Task.detached(priority: .userInitiated) { SpaceScanner.scan(t, progress: p) }.value
            timer.invalidate()
            elapsed = Date().timeIntervalSince(start)
            root = node
            current = node
            phase = .results
        }
    }

    func cancel() { progress.cancel() }

    func open(_ n: SpaceNode) {
        guard n.isDir, !n.isAggregate, !n.children.isEmpty, let cur = current else { return }
        back.append(cur)
        forward = []
        current = n
        hovered = nil
    }

    func goTo(_ n: SpaceNode) {
        guard let cur = current, n !== cur else { return }
        back.append(cur); forward = []; current = n; hovered = nil
    }

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }
    func goBack() { guard let p = back.popLast(), let c = current else { return }; forward.append(c); current = p }
    func goForward() { guard let n = forward.popLast(), let c = current else { return }; back.append(c); current = n }

    // MARK: Selection

    static let protectedRoots: Set<String> = [
        "/", "/System", "/Library", "/Applications", "/Users", "/usr", "/bin", "/sbin", "/private",
        "/opt", "/cores", "/var", "/etc", "/tmp",
    ]

    func isProtected(_ n: SpaceNode) -> Bool {
        if n.isAggregate { return true }
        let p = n.path
        if Self.protectedRoots.contains(p) || p == FS.home.path || p == FS.library.path { return true }
        if p.hasPrefix("/System/") || p.hasPrefix("/bin/") || p.hasPrefix("/sbin/") { return true }
        if p.hasPrefix("/usr/") && !p.hasPrefix("/usr/local/") { return true }
        if p.hasPrefix("/private/") && !p.hasPrefix("/private/tmp/") { return true }
        if p.hasPrefix("/Library/Apple/") { return true }
        return !Privileged.isSafe(p)
    }

    func risk(_ n: SpaceNode) -> CleanItem {
        RiskAssessor.assess(CleanItem(url: n.url, size: n.size), category: "space")
    }

    func toggle(_ n: SpaceNode) {
        guard !isProtected(n) else { return }
        if selected[n.id] != nil { selected[n.id] = nil } else { selected[n.id] = n }
    }

    var selectedSize: Int64 { selected.values.reduce(0) { $0 + $1.size } }

    func removeSelected() {
        let nodes = Array(selected.values)
        let items = nodes.map { CleanItem(url: $0.url, size: $0.size) }
        Task {
            let r = await Task.detached { Remover.remove(items, mode: .trash) }.value
            let failedNames = Set(r.failed)
            for n in nodes where !failedNames.contains(n.url.lastPathComponent) {
                n.parent?.removeChild(n)
            }
            selected = [:]
            ActivityLog.shared.add("Carte de l'espace", "\(r.removed) élément(s) placés dans la corbeille", bytes: r.freed)
            message = r.failed.isEmpty
                ? "\(Fmt.bytes(r.freed)) placés dans la corbeille."
                : "\(Fmt.bytes(r.freed)) placés dans la corbeille. Échec pour : \(r.failed.joined(separator: ", "))"
            objectWillChange.send()
        }
    }

    func reset() {
        phase = .intro; root = nil; current = nil; selected = [:]; hovered = nil
        back = []; forward = []
        DispatchQueue.main.async { Memory.relief() }
    }
}

struct SpaceLensView: View {
    @ObservedObject var vm: SpaceLensVM
    @EnvironmentObject var monitor: SystemMonitor
    let section = AppSection.space

    var body: some View {
        switch vm.phase {
        case .intro:
            HeroView(section: section,
                     subtitle: "Visualisez ce qui occupe votre disque et faites le ménage en quelques secondes.",
                     features: [
                        Feature(icon: "circle.hexagongrid.fill", title: "Carte visuelle du stockage", detail: "Chaque bulle est proportionnelle à sa taille"),
                        Feature(icon: "eye.fill", title: "Fichiers cachés révélés", detail: "Inclut les dossiers invisibles"),
                        Feature(icon: "bolt.fill", title: "Analyse ultra-rapide", detail: "Lecture parallèle sur tous les cœurs"),
                     ],
                     action: vm.scan) {
                Menu {
                    Button("Macintosh HD (disque entier)") { vm.target = URL(fileURLWithPath: "/") }
                    Button("Dossier personnel") { vm.target = FS.home }
                    Divider()
                    Button("Choisir un dossier…") { if let u = FS.chooseFolder(start: vm.target) { vm.target = u } }
                } label: {
                    HStack {
                        Image(systemName: vm.target.path == "/" ? "internaldrive.fill" : "folder.fill")
                        Text(vm.target.path == "/" ? "Macintosh HD" : (vm.target == FS.home ? "Dossier personnel" : vm.target.lastPathComponent))
                        Spacer()
                        Text("\(Fmt.bytes(monitor.diskFree)) libres").font(.system(size: 11)).foregroundStyle(Palette.textSecondary)
                    }
                    .padding(10).frame(width: 320).glass(10)
                }
                .menuStyle(.borderlessButton).frame(width: 320).padding(.top, 8)
            }
        case .scanning, .working, .done:
            ScanningView(section: section, title: "Cartographie du disque…", status: vm.status, onCancel: vm.cancel)
        case .results:
            if let cur = vm.current { results(cur) }
        }
    }

    // MARK: Results

    private func results(_ cur: SpaceNode) -> some View {
        VStack(spacing: 14) {
            navBar(cur)
            HStack(spacing: 16) {
                sidePanel(cur).frame(width: 380)
                BubbleChart(node: cur, section: section, vm: vm)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            BottomBar(summary: vm.selected.isEmpty ? "Aucun élément sélectionné" : "\(vm.selected.count) élément(s) · \(Fmt.bytes(vm.selectedSize))",
                      detail: vm.selected.isEmpty ? "Cochez des dossiers ou fichiers dans la liste" : "Ils seront placés dans la corbeille",
                      actionTitle: "Vérifier et supprimer", accent: section.accent,
                      disabled: vm.selected.isEmpty) { vm.confirm = true }
        }
        .padding(.horizontal, 22).padding(.bottom, 22).padding(.top, 8)
        .alert("Placer \(vm.selected.count) élément(s) dans la corbeille ?", isPresented: $vm.confirm) {
            Button("Annuler", role: .cancel) {}
            Button("Supprimer \(Fmt.bytes(vm.selectedSize))", role: .destructive) { vm.removeSelected() }
        } message: {
            let list = vm.selected.values.sorted { $0.size > $1.size }.prefix(6).map { n -> String in
                let r = vm.risk(n)
                return "• \(n.name) — \(Fmt.bytes(n.size))" + (r.risk == .sensitive ? "\n  ⚠️ \(r.riskNote ?? "Sensible")" : "")
            }.joined(separator: "\n")
            Text(list + (vm.selected.count > 6 ? "\n…" : "") + "\n\nRécupérables depuis la corbeille.")
        }
        .alert(item: Binding(get: { vm.message.map { MessageBox(text: $0) } }, set: { _ in vm.message = nil })) { m in
            Alert(title: Text(m.text))
        }
    }

    private func navBar(_ cur: SpaceNode) -> some View {
        HStack(spacing: 10) {
            Button { vm.reset() } label: {
                Label("Recommencer", systemImage: "arrow.counterclockwise").font(.system(size: 12.5, weight: .medium))
            }
            .buttonStyle(PillButtonStyle())
            HStack(spacing: 2) {
                navButton("chevron.left", enabled: vm.canGoBack, action: vm.goBack)
                navButton("chevron.right", enabled: vm.canGoForward, action: vm.goForward)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(cur.trail) { n in
                        Button { vm.goTo(n) } label: {
                            HStack(spacing: 5) {
                                if n.parent == nil {
                                    Image(systemName: n.path == "/" ? "internaldrive.fill" : "folder.fill").font(.system(size: 11))
                                }
                                Text(n.name).font(.system(size: 12.5, weight: n === cur ? .semibold : .regular))
                            }
                            .foregroundStyle(n === cur ? .white : Palette.textSecondary)
                        }
                        .buttonStyle(.plain)
                        if n !== cur { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.textTertiary) }
                    }
                }
                .padding(.horizontal, 14)
            }
            .frame(height: 34)
            .background(Capsule().fill(Color.white.opacity(0.05)))
            .overlay(Capsule().strokeBorder(Palette.stroke, lineWidth: 1))
            Button { FS.reveal([cur.url]) } label: { Label("Finder", systemImage: "folder") }.buttonStyle(PillButtonStyle())
        }
    }

    private func navButton(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.white.opacity(enabled ? 0.08 : 0.03)))
                .foregroundStyle(enabled ? .white : Palette.textTertiary)
        }
        .buttonStyle(.plain).disabled(!enabled)
    }

    private func sidePanel(_ cur: SpaceNode) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                FileIcon(url: cur.url, size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(cur.name).font(.system(size: 18, weight: .semibold, design: .rounded)).lineLimit(1)
                    HStack(spacing: 8) {
                        Text(Fmt.bytes(cur.size))
                        if cur.parent == nil, let root = vm.root {
                            Text("·")
                            Text("\(root.itemCount.formatted()) éléments")
                            Text("·")
                            Text(String(format: "%.1f s", vm.elapsed))
                        } else {
                            Text("·")
                            Text("\(cur.children.count) éléments")
                        }
                    }
                    .font(.system(size: 12)).foregroundStyle(Palette.textSecondary)
                }
            }
            .padding(16)
            Divider().overlay(Palette.stroke)

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(cur.children) { n in row(n, parentSize: cur.size) }
                }
                .padding(8)
            }

            if vm.root?.path == "/" {
                Divider().overlay(Palette.stroke)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Macintosh HD").font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Text("\(Fmt.bytes(monitor.diskTotal - monitor.diskFree)) sur \(Fmt.bytes(monitor.diskTotal)) utilisés")
                            .font(.system(size: 11)).foregroundStyle(Palette.textSecondary)
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.08))
                            Capsule().fill(section.vivid).frame(width: g.size.width * monitor.diskUsedFraction)
                        }
                    }.frame(height: 5)
                }
                .padding(14)
            }
        }
        .glass(18)
    }

    private func row(_ n: SpaceNode, parentSize: Int64) -> some View {
        let isProtected = vm.isProtected(n)
        let isSelected = vm.selected[n.id] != nil
        let isHovered = vm.hovered == n.id
        let frac = parentSize > 0 ? Double(n.size) / Double(parentSize) : 0
        let risk = vm.risk(n)
        return HStack(spacing: 10) {
            Group {
                if isProtected {
                    Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Palette.textTertiary)
                        .help("Élément système protégé")
                } else {
                    Button { vm.toggle(n) } label: { CheckMark(state: isSelected ? .all : .none, accent: section.accent) }
                        .buttonStyle(.plain)
                }
            }
            .frame(width: 20)
            if n.isAggregate {
                Image(systemName: "square.stack.3d.up.fill").font(.system(size: 16)).frame(width: 28).foregroundStyle(Palette.textTertiary)
            } else {
                FileIcon(url: n.url, size: 28)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(n.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    if risk.risk == .sensitive { RiskBadge(risk: .sensitive).help(risk.riskNote ?? "") }
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.06))
                        Capsule().fill(section.vivid).frame(width: max(2, g.size.width * frac))
                    }
                }.frame(height: 3)
            }
            Text(Fmt.bytes(n.size)).font(.system(size: 12, weight: .semibold).monospacedDigit())
                .frame(width: 74, alignment: .trailing)
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Palette.textTertiary)
                .opacity(n.isDir && !n.isAggregate && !n.children.isEmpty ? 1 : 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(isSelected ? section.accent.opacity(0.14) : (isHovered ? Color.white.opacity(0.07) : .clear)))
        .contentShape(Rectangle())
        .onTapGesture { vm.open(n) }
        .onHover { vm.hovered = $0 ? n.id : (vm.hovered == n.id ? nil : vm.hovered) }
        .contextMenu {
            if !n.isAggregate {
                Button("Afficher dans le Finder") { FS.reveal([n.url]) }
                if !isProtected { Button(isSelected ? "Désélectionner" : "Sélectionner") { vm.toggle(n) } }
            }
        }
    }
}

// MARK: - Bubbles

struct BubbleChart: View {
    let node: SpaceNode
    let section: AppSection
    @ObservedObject var vm: SpaceLensVM
    @Local private var appeared = VisualEffect.offscreen

    var body: some View {
        GeometryReader { geo in
            let items = Array(node.children.filter { $0.size > 0 }.prefix(14))
            let bubbles = BubbleLayout.layout(items.map { Double($0.size) },
                                              in: CGRect(origin: .zero, size: geo.size).insetBy(dx: 16, dy: 16))
            ZStack {
                ForEach(Array(zip(items.indices, items)), id: \.1.id) { idx, n in
                    if idx < bubbles.count {
                        BubbleView(node: n, radius: bubbles[idx].radius, index: idx, section: section,
                                   hovered: vm.hovered == n.id, selected: vm.selected[n.id] != nil)
                            .position(bubbles[idx].center)
                            .scaleEffect(appeared ? 1 : 0.4)
                            .opacity(appeared ? 1 : 0)
                            .animation(.spring(response: 0.55, dampingFraction: 0.72).delay(Double(idx) * 0.03), value: appeared)
                            .onHover { vm.hovered = $0 ? n.id : (vm.hovered == n.id ? nil : vm.hovered) }
                            .onTapGesture { vm.open(n) }
                            .help("\(n.name) — \(Fmt.bytes(n.size))")
                    }
                }
            }
        }
        .id(node.id)
        .onAppear {
            guard !VisualEffect.offscreen else { return }
            appeared = false
            DispatchQueue.main.async { appeared = true }
        }
    }
}

struct BubbleView: View {
    let node: SpaceNode
    let radius: CGFloat
    let index: Int
    let section: AppSection
    let hovered: Bool
    let selected: Bool

    private var tint: Color {
        let tints = [section.accent, section.accent2, Color(hex: 0x6CB4FF), Color(hex: 0xC678FF), Color(hex: 0x5FE0CC)]
        return tints[index % tints.count]
    }

    var body: some View {
        let d = radius * 2
        ZStack {
            Circle().fill(tint.opacity(hovered ? 0.35 : 0.18)).blur(radius: radius * 0.35)
            Circle()
                .fill(RadialGradient(colors: [tint.opacity(0.42), tint.opacity(0.12), Color.white.opacity(0.03)],
                                     center: UnitPoint(x: 0.35, y: 0.25), startRadius: 0, endRadius: radius * 1.3))
            Circle()
                .fill(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center))
                .padding(radius * 0.08)
                .mask(Circle())
            Circle()
                .strokeBorder(selected ? section.accent : Color.white.opacity(hovered ? 0.55 : 0.22),
                              lineWidth: selected ? 3 : 1)
            content
        }
        .frame(width: d, height: d)
        .scaleEffect(hovered ? 1.04 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: hovered)
    }

    @ViewBuilder private var content: some View {
        if radius > 34 {
            VStack(spacing: radius * 0.04) {
                icon.frame(width: radius * 0.7, height: radius * 0.7)
                if radius > 58 {
                    Text(node.name)
                        .font(.system(size: min(18, max(11, radius * 0.16)), weight: .semibold))
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: radius * 1.5)
                    Text(Fmt.bytes(node.size))
                        .font(.system(size: min(16, max(10, radius * 0.13)), weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
        } else if radius > 14 {
            icon.frame(width: radius, height: radius)
        }
    }

    @ViewBuilder private var icon: some View {
        if node.isAggregate {
            Image(systemName: "square.stack.3d.up.fill").resizable().aspectRatio(contentMode: .fit)
                .foregroundStyle(.white.opacity(0.7)).padding(radius * 0.08)
        } else {
            Image(nsImage: FS.icon(node.url)).resizable().aspectRatio(contentMode: .fit)
                .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
        }
    }
}
