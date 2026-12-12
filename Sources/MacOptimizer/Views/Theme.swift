import SwiftUI
import AppKit

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

/// Design tokens.
enum Palette {
    static let base = Color(hex: 0x0B0B12)          // window background
    static let surface = Color.white.opacity(0.045) // cards
    static let stroke = Color.white.opacity(0.08)
    static let textSecondary = Color.white.opacity(0.62)
    static let textTertiary = Color.white.opacity(0.40)
    static let brand = [Color(hex: 0x8B7CFF), Color(hex: 0x5EC8FF), Color(hex: 0xF08BD6)]
}

enum AppSection: String, CaseIterable, Identifiable {
    case smart, cleanup, protection, performance, applications, clutter, space, devtools, monitor, activity

    var id: String { rawValue }

    static let main: [AppSection] = [.smart, .cleanup, .protection, .performance, .applications, .clutter, .space, .devtools]
    static let secondary: [AppSection] = [.monitor, .activity]

    var title: String {
        switch self {
        case .smart: "Analyse intelligente"
        case .cleanup: "Nettoyage"
        case .protection: "Protection"
        case .performance: "Performance"
        case .applications: "Applications"
        case .clutter: "Encombrement"
        case .space: "Carte de l'espace"
        case .devtools: "Développement"
        case .monitor: "Moniteur"
        case .activity: "Activité"
        }
    }

    var icon: String {
        switch self {
        case .smart: "sparkles"
        case .cleanup: "wind"
        case .protection: "shield.lefthalf.filled"
        case .performance: "bolt.fill"
        case .applications: "square.grid.2x2.fill"
        case .clutter: "doc.on.doc.fill"
        case .space: "circle.hexagongrid.fill"
        case .devtools: "chevron.left.forwardslash.chevron.right"
        case .monitor: "waveform.path.ecg"
        case .activity: "clock.fill"
        }
    }

    /// Primary tint of the section.
    var accent: Color {
        switch self {
        case .smart: Color(hex: 0xA594FF)
        case .cleanup: Color(hex: 0x4ADE9B)
        case .protection: Color(hex: 0xFF7A9C)
        case .performance: Color(hex: 0xFFC15E)
        case .applications: Color(hex: 0x6CB4FF)
        case .clutter: Color(hex: 0x3FD9C5)
        case .space: Color(hex: 0x8F95FF)
        case .devtools: Color(hex: 0xFF9E6B)
        case .monitor: Color(hex: 0x6FE3F5)
        case .activity: Color(hex: 0xC9BEFF)
        }
    }

    /// Secondary tint used for the background aura and gradients.
    var accent2: Color {
        switch self {
        case .smart: Color(hex: 0x5B5BF0)
        case .cleanup: Color(hex: 0x1FA7C9)
        case .protection: Color(hex: 0xB84DD8)
        case .performance: Color(hex: 0xF5703A)
        case .applications: Color(hex: 0x6A5CF5)
        case .clutter: Color(hex: 0x2D8CE0)
        case .space: Color(hex: 0xB45CF0)
        case .devtools: Color(hex: 0xE5486F)
        case .monitor: Color(hex: 0x3D7BF5)
        case .activity: Color(hex: 0x6B7A99)
        }
    }

    var colors: [Color] { [accent, accent2] }

    /// Soft gradient for tinted surfaces.
    var gradient: LinearGradient {
        LinearGradient(colors: [accent.opacity(0.30), accent2.opacity(0.12)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Strong gradient for buttons and badges.
    var vivid: LinearGradient {
        LinearGradient(colors: [accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Dark window background with a soft colored aura for the current section.
struct AppBackground: View {
    let section: AppSection

    var body: some View {
        ZStack {
            VisualEffect(material: .underWindowBackground)
            Palette.base.opacity(0.9)
            GeometryReader { g in
                ZStack {
                    Circle()
                        .fill(section.accent.opacity(0.32))
                        .frame(width: g.size.width * 0.75)
                        .blur(radius: 140)
                        .position(x: g.size.width * 0.78, y: g.size.height * 0.12)
                    Circle()
                        .fill(section.accent2.opacity(0.28))
                        .frame(width: g.size.width * 0.6)
                        .blur(radius: 150)
                        .position(x: g.size.width * 0.35, y: g.size.height * 1.0)
                }
            }
            // Fine grain to avoid banding.
            LinearGradient(colors: [.white.opacity(0.02), .clear], startPoint: .top, endPoint: .bottom)
        }
        .animation(.easeInOut(duration: 0.6), value: section)
    }
}

/// Native blur; falls back to a flat color when rendering offscreen (snapshots).
struct VisualEffect: View {
    nonisolated(unsafe) static var offscreen = false
    var material: NSVisualEffectView.Material
    var body: some View {
        if Self.offscreen { Palette.base } else { NativeBlur(material: material) }
    }
}

private struct NativeBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blending
        v.state = .active
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.material = material
        v.blendingMode = blending
    }
}
