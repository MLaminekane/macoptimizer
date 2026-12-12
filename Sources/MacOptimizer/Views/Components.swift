import SwiftUI
import AppKit
import ImageIO

// MARK: - Styling

struct GlassBackground: ViewModifier {
    var radius: CGFloat
    var opacity: Double
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.white.opacity(opacity)))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.11), .white.opacity(0.04)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1)
            )
    }
}

extension View {
    func glass(_ radius: CGFloat = 16, opacity: Double = 0.045) -> some View {
        modifier(GlassBackground(radius: radius, opacity: opacity))
    }
}

struct PillButtonStyle: ButtonStyle {
    var color: Color? = nil
    var large = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: large ? 14 : 12, weight: .medium))
            .padding(.horizontal, large ? 22 : 12)
            .padding(.vertical, large ? 10 : 6)
            .background(Capsule().fill(color ?? Color.white.opacity(0.08)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(color == nil ? 0.10 : 0.18), lineWidth: 1))
            .foregroundStyle(.white)
            .opacity(configuration.isPressed ? 0.65 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .contentShape(Capsule())
    }
}

// MARK: - Hero

struct HeroArt: View {
    let section: AppSection
    @Local private var float = false

    var body: some View {
        ZStack {
            // Aura
            Circle().fill(section.accent.opacity(0.35)).frame(width: 240, height: 240).blur(radius: 80)
            Circle().fill(section.accent2.opacity(0.35)).frame(width: 160, height: 160).blur(radius: 60).offset(x: 50, y: 60)

            // Back plate
            RoundedRectangle(cornerRadius: 58, style: .continuous)
                .fill(section.vivid.opacity(0.35))
                .frame(width: 196, height: 196)
                .rotationEffect(.degrees(12))
                .offset(x: 18, y: 14)
                .blur(radius: 1)

            // Glass card
            RoundedRectangle(cornerRadius: 58, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 58, style: .continuous)
                        .fill(LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.02)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 58, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.04)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                )
                .frame(width: 210, height: 210)
                .rotationEffect(.degrees(-6))
                .shadow(color: .black.opacity(0.4), radius: 40, y: 26)

            Image(systemName: section.icon)
                .font(.system(size: 84, weight: .medium))
                .foregroundStyle(LinearGradient(colors: [.white, section.accent], startPoint: .top, endPoint: .bottom))
                .shadow(color: section.accent.opacity(0.7), radius: 24)
                .rotationEffect(.degrees(-6))
        }
        .offset(y: float ? -6 : 6)
        .animation(.easeInOut(duration: 3.6).repeatForever(autoreverses: true), value: float)
        .onAppear { float = true }
    }
}

struct Feature: Identifiable {
    var id: String { title }
    let icon: String
    let title: String
    let detail: String
}

struct FeatureRow: View {
    let feature: Feature
    let section: AppSection
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: feature.icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(section.vivid)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            VStack(alignment: .leading, spacing: 2) {
                Text(feature.title).font(.system(size: 14, weight: .semibold))
                Text(feature.detail).font(.system(size: 12)).foregroundStyle(Palette.textSecondary)
            }
        }
    }
}

struct HeroView<Extra: View>: View {
    let section: AppSection
    let subtitle: String
    let features: [Feature]
    var buttonTitle = "Analyser"
    let action: () -> Void
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 20)
            HStack(spacing: 64) {
                HeroArt(section: section).frame(width: 280, height: 280)
                VStack(alignment: .leading, spacing: 14) {
                    Text(section.title)
                        .font(.system(size: 38, weight: .semibold, design: .rounded))
                        .tracking(-0.5)
                    Text(subtitle).font(.system(size: 15)).foregroundStyle(Palette.textSecondary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(features) { FeatureRow(feature: $0, section: section) }
                    }.padding(.top, 10)
                    extra()
                }
                .frame(maxWidth: 430, alignment: .leading)
            }
            Spacer(minLength: 20)
            ScanButton(title: buttonTitle, section: section, action: action)
                .padding(.bottom, 36)
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension HeroView where Extra == EmptyView {
    init(section: AppSection, subtitle: String, features: [Feature], buttonTitle: String = "Analyser", action: @escaping () -> Void) {
        self.init(section: section, subtitle: subtitle, features: features, buttonTitle: buttonTitle, action: action) { EmptyView() }
    }
}

struct ScanButton: View {
    let title: String
    let section: AppSection
    let action: () -> Void
    @Local private var pulse = false
    @Local private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(section.accent.opacity(0.5), lineWidth: 1.5)
                    .frame(width: 104, height: 104)
                    .scaleEffect(pulse ? 1.45 : 1)
                    .opacity(pulse ? 0 : 0.8)
                Circle()
                    .fill(section.vivid)
                    .frame(width: 100, height: 100)
                    .overlay(Circle().fill(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .top, endPoint: .center)))
                    .overlay(Circle().strokeBorder(.white.opacity(0.45), lineWidth: 1))
                    .shadow(color: section.accent.opacity(hovering ? 0.75 : 0.5), radius: hovering ? 30 : 22, y: 6)
                Text(title).font(.system(size: 16, weight: .semibold, design: .rounded))
            }
            .scaleEffect(hovering ? 1.04 : 1)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.2), value: hovering)
        .onAppear {
            withAnimation(.easeOut(duration: 2.2).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}

// MARK: - Progress / done

struct ScanningView: View {
    let section: AppSection
    let title: String
    let status: String
    var onCancel: (() -> Void)? = nil
    @Local private var spin = false

    var body: some View {
        VStack(spacing: 26) {
            Spacer()
            ZStack {
                Circle().stroke(.white.opacity(0.1), lineWidth: 10).frame(width: 210, height: 210)
                Circle().trim(from: 0, to: 0.3)
                    .stroke(AngularGradient(colors: [section.accent.opacity(0), section.accent], center: .center),
                            style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .frame(width: 210, height: 210)
                    .rotationEffect(.degrees(spin ? 360 : 0))
                Circle().fill(section.accent.opacity(0.25)).frame(width: 150, height: 150).blur(radius: 30)
                Image(systemName: section.icon).font(.system(size: 66, weight: .semibold))
            }
            .onAppear {
                withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { spin = true }
            }
            Text(title).font(.system(size: 26, weight: .bold, design: .rounded))
            Text(status).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 560)
            if let onCancel {
                Button("Arrêter", action: onCancel).buttonStyle(PillButtonStyle())
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DoneView: View {
    let section: AppSection
    let title: String
    let detail: String
    var failures: [String] = []
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            ZStack {
                Circle().fill(section.accent.opacity(0.4)).frame(width: 200, height: 200).blur(radius: 50)
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 110))
                    .foregroundStyle(.white, section.accent)
                    .shadow(color: section.accent, radius: 20)
            }
            Text(title).font(.system(size: 32, weight: .bold, design: .rounded))
            Text(detail).font(.system(size: 15)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
            if !failures.isEmpty {
                Text("\(failures.count) élément(s) n'ont pas pu être traités (en cours d'utilisation ou protégés) : \(failures.prefix(4).joined(separator: ", "))\(failures.count > 4 ? "…" : "")")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center).frame(maxWidth: 520)
            }
            Button("Terminé", action: onClose).buttonStyle(PillButtonStyle(color: section.accent.opacity(0.6), large: true))
                .padding(.top, 10)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Result scaffolding

struct ResultsHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    var onBack: (() -> Void)?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left").font(.system(size: 14, weight: .bold))
                        .frame(width: 32, height: 32).background(Circle().fill(.white.opacity(0.12)))
                }.buttonStyle(.plain).help("Retour")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 24, weight: .semibold, design: .rounded)).tracking(-0.3)
                Text(subtitle).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
            }
            Spacer()
            trailing()
        }
    }
}

extension ResultsHeader where Trailing == EmptyView {
    init(title: String, subtitle: String, onBack: (() -> Void)? = nil) {
        self.init(title: title, subtitle: subtitle, onBack: onBack) { EmptyView() }
    }
}

struct BottomBar: View {
    let summary: String
    var detail: String? = nil
    let actionTitle: String
    let accent: Color
    var disabled = false
    let action: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(summary).font(.system(size: 16, weight: .semibold, design: .rounded))
                if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)) }
            }
            Spacer()
            Button(action: action) {
                Text(actionTitle).frame(minWidth: 120)
            }
            .buttonStyle(PillButtonStyle(color: disabled ? .white.opacity(0.08) : accent.opacity(0.75), large: true))
            .disabled(disabled)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .glass(18, opacity: 0.055)
    }
}

struct TabBar<T: Hashable>: View {
    let tabs: [(T, String, String)]
    @Binding var selection: T
    let accent: Color

    var body: some View {
        HStack(spacing: 6) {
            ForEach(tabs, id: \.0) { tab in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { selection = tab.0 }
                } label: {
                    Label(tab.1, systemImage: tab.2)
                        .font(.system(size: 12.5, weight: selection == tab.0 ? .semibold : .medium))
                        .foregroundStyle(selection == tab.0 ? .white : Palette.textSecondary)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Capsule().fill(selection == tab.0 ? Color.white.opacity(0.11) : .clear))
                        .overlay(Capsule().strokeBorder(selection == tab.0 ? accent.opacity(0.35) : .clear, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.white.opacity(0.035)))
        .overlay(Capsule().strokeBorder(Palette.stroke, lineWidth: 1))
    }
}

struct CheckMark: View {
    let state: SelState
    let accent: Color
    var body: some View {
        Image(systemName: state == .all ? "checkmark.circle.fill" : state == .some ? "minus.circle.fill" : "circle")
            .font(.system(size: 17))
            .foregroundStyle(state == .none ? Color.white.opacity(0.45) : accent)
            .contentShape(Rectangle())
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    var detail: String? = nil
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(.white.opacity(0.5))
            Text(title).font(.system(size: 16, weight: .semibold))
            if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

struct FDABanner: View {
    @Local private var hasAccess = FS.hasFullDiskAccess
    @Local private var openedSettings = false

    var body: some View {
        if !hasAccess {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield.fill").foregroundStyle(.yellow)
                VStack(alignment: .leading, spacing: 1) {
                    Text(openedSettings ? "Déjà activé ? Relancez l'app" : "Accès complet au disque recommandé")
                        .font(.system(size: 12, weight: .semibold))
                    Text(openedSettings ? "macOS n'applique l'autorisation qu'au redémarrage de l'app."
                                        : "Pour analyser Mail, Safari et la corbeille.")
                        .font(.system(size: 11)).foregroundStyle(Palette.textSecondary)
                }
                Spacer()
                Button("Autoriser") { openedSettings = true; FS.openFullDiskAccessSettings() }
                    .buttonStyle(PillButtonStyle())
                if openedSettings {
                    Button("Relancer") { FS.relaunch() }.buttonStyle(PillButtonStyle(color: Color(hex: 0x8B7CFF).opacity(0.6)))
                }
            }
            .padding(10).glass(12)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                hasAccess = FS.hasFullDiskAccess
            }
        }
    }
}

struct FileIcon: View {
    let url: URL
    var size: CGFloat = 22
    var body: some View {
        Image(nsImage: FS.icon(url)).resizable().frame(width: size, height: size)
    }
}

struct ThumbnailView: View {
    let url: URL
    var size: CGFloat = 120
    @Local private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.25))
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .task(id: url) {
            let u = url, px = size * 2
            image = await Task.detached(priority: .utility) { () -> NSImage? in
                guard let src = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                             kCGImageSourceThumbnailMaxPixelSize: px,
                                             kCGImageSourceCreateThumbnailWithTransform: true]
                guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
                return NSImage(cgImage: cg, size: .zero)
            }.value
        }
    }
}

struct RingGauge: View {
    let value: Double
    let accent: Color
    var lineWidth: CGFloat = 12
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.1), lineWidth: lineWidth)
            Circle().trim(from: 0, to: max(0.001, min(1, value)))
                .stroke(AngularGradient(colors: [accent.opacity(0.6), accent], center: .center),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.6), value: value)
        }
    }
}

// MARK: - Item rows

struct ItemRow: View {
    let item: CleanItem
    let selected: Bool
    let accent: Color
    var showDate = false
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: toggle) { CheckMark(state: selected ? .all : .none, accent: accent) }.buttonStyle(.plain)
            FileIcon(url: item.url)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    if item.risk > .safe { RiskBadge(risk: item.risk) }
                }
                Text(FS.tilde(item.url.path)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1).truncationMode(.middle)
                if item.risk > .safe, let note = item.riskNote {
                    Text(note).font(.system(size: 11)).foregroundStyle(item.risk.color.opacity(0.95))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .help(item.riskNote ?? item.risk.summary)
            Spacer(minLength: 8)
            if showDate, let d = item.date {
                Text(Fmt.date(d)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            }
            Text(Fmt.bytes(item.size)).font(.system(size: 12, weight: .semibold).monospacedDigit())
                .frame(width: 80, alignment: .trailing)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9).fill(selected ? (item.risk == .sensitive ? item.risk.color.opacity(0.14) : accent.opacity(0.12)) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected && item.risk == .sensitive ? item.risk.color.opacity(0.5) : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .contextMenu {
            Button("Afficher dans le Finder") { FS.reveal([item.url]) }
            Button("Ouvrir") { NSWorkspace.shared.open(item.url) }
            Button("Copier le chemin") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.url.path, forType: .string)
            }
        }
    }
}

struct RiskBadge: View {
    let risk: Risk
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: risk.icon).font(.system(size: 8.5, weight: .bold))
            Text(risk.label).font(.system(size: 9.5, weight: .bold))
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(Capsule().fill(risk.color.opacity(0.18)))
        .overlay(Capsule().strokeBorder(risk.color.opacity(0.35), lineWidth: 0.5))
        .foregroundStyle(risk.color)
        .help(risk.summary)
    }
}

/// Legend explaining the three sensitivity levels.
struct RiskLegend: View {
    var body: some View {
        HStack(spacing: 14) {
            ForEach([Risk.safe, .caution, .sensitive], id: \.self) { r in
                HStack(spacing: 4) {
                    Circle().fill(r.color).frame(width: 7, height: 7)
                    Text(r.label).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Palette.textSecondary)
                }
                .help(r.summary)
            }
            Text("Les éléments sensibles ne sont jamais cochés automatiquement.")
                .font(.system(size: 10.5)).foregroundStyle(Palette.textTertiary)
        }
    }
}

/// Two-pane review of categories with per-item selection.
struct CategoryResultsView: View {
    @Binding var categories: [CleanCategory]
    let accent: Color
    @Local private var focus: String?

    var body: some View {
        HStack(spacing: 14) {
            ScrollView {
                VStack(spacing: 6) {
                    ForEach($categories) { $cat in
                        categoryRow($cat)
                    }
                }.padding(6)
            }
            .frame(width: 300)
            .glass(16)

            Group {
                if let idx = categories.firstIndex(where: { $0.id == focus }) {
                    itemPane($categories[idx])
                } else {
                    EmptyState(icon: "sparkles", title: "Rien à afficher")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glass(16)
        }
        .onAppear {
            if focus == nil || !categories.contains(where: { $0.id == focus }) {
                focus = categories.first(where: { !$0.items.isEmpty })?.id ?? categories.first?.id
            }
        }
    }

    private func categoryRow(_ cat: Binding<CleanCategory>) -> some View {
        let c = cat.wrappedValue
        let isFocused = focus == c.id
        return HStack(spacing: 10) {
            Button { cat.wrappedValue.toggleAll() } label: { CheckMark(state: c.selectionState, accent: accent) }
                .buttonStyle(.plain).disabled(c.items.isEmpty)
            Image(systemName: c.icon).frame(width: 22).foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(c.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if c.maxRisk > .safe {
                        Image(systemName: c.maxRisk.icon).font(.system(size: 10)).foregroundStyle(c.maxRisk.color)
                            .help("Contient des éléments « \(c.maxRisk.label) »")
                    }
                }
                Text(c.items.isEmpty ? (c.note == nil ? "Rien trouvé" : "Accès limité") : "\(c.items.count) élément(s)")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            }
            Spacer()
            Text(Fmt.bytes(c.selectionState == .none ? c.total : c.selectedSize))
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(c.selectionState == .none ? .white.opacity(0.5) : .white)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 11).fill(isFocused ? Color.white.opacity(0.14) : .clear))
        .contentShape(Rectangle())
        .onTapGesture { focus = c.id }
    }

    private func itemPane(_ cat: Binding<CleanCategory>) -> some View {
        let c = cat.wrappedValue
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(c.title).font(.system(size: 18, weight: .bold))
                    Text(c.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(modeText(c.mode)).font(.system(size: 11, weight: .medium)).foregroundStyle(accent)
                    if c.maxRisk > .safe { RiskLegend().padding(.top, 2) }
                }
                Spacer()
                if !c.items.isEmpty {
                    Button(c.selectionState == .all ? "Tout désélectionner" : "Tout sélectionner") { cat.wrappedValue.toggleAll() }
                        .buttonStyle(PillButtonStyle())
                }
            }
            if let note = c.note {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text(note).font(.system(size: 12))
                    Spacer()
                    Button("Réglages") { FS.openFullDiskAccessSettings() }.buttonStyle(PillButtonStyle())
                    Button("Relancer") { FS.relaunch() }.buttonStyle(PillButtonStyle())
                }.padding(10).glass(10)
            }
            if c.items.isEmpty {
                EmptyState(icon: "checkmark.circle", title: "Rien à nettoyer ici")
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(c.items) { item in
                            ItemRow(item: item, selected: c.selected.contains(item.id), accent: accent, showDate: item.date != nil) {
                                cat.wrappedValue.toggle(item.id)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
    }

    private func modeText(_ m: RemovalMode) -> String {
        switch m {
        case .trash: "Les éléments seront placés dans la corbeille."
        case .delete: "Les éléments seront supprimés définitivement."
        case .deleteContents: "Le contenu sera supprimé définitivement (les dossiers sont conservés)."
        }
    }
}
