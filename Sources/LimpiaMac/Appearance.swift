import SwiftUI

enum AppAppearance: String {
    case system, light, dark

    var override: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

struct AppearanceControl: View {
    @AppStorage("appearance") private var preference = AppAppearance.system
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: scheme == .dark ? "moon.fill" : "moon")
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Modo oscuro").font(.system(size: 12, weight: .medium))
                if preference == .system {
                    Text("Según el sistema")
                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.68))
                } else {
                    Button { preference = .system } label: {
                        HStack(spacing: 3) {
                            Text("Seguir al sistema")
                            Image(systemName: "arrow.counterclockwise")
                        }
                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.9))
                    }
                    .buttonStyle(.plain)
                    .help("Usar la apariencia de macOS, incluidos los cambios automáticos")
                }
            }
            .fixedSize()
            Spacer(minLength: 0)
            Toggle("Modo oscuro", isOn: Binding(
                get: { scheme == .dark },
                set: { preference = $0 ? .dark : .light }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Color(red: 0.20, green: 0.57, blue: 0.42))
            .help("Cambiar solo la apariencia de LimpiaMac")
        }
        // nil restores live system changes for both SwiftUI and native macOS windows.
        .onAppear { NSApp.appearance = preference.override }
        .onChange(of: preference) { NSApp.appearance = $0.override }
    }
}

enum Palette {
    static let paper = adaptive(0xF7F5ED, 0x17211F)
    static let surface = adaptive(0xFFFFFF, 0x2A3935)
    static let ink = adaptive(0x21362E, 0xEFF4EC)
    static let muted = adaptive(0x626E60, 0xAEBFB7)
    static let line = adaptive(0xDBDED1, 0x394B45)
    static let green = adaptive(0x36634F, 0x91D8B4)
    static let onGreen = adaptive(0xFFFFFF, 0x102D22)
    static let accent = adaptive(0xB34B2B, 0xFFA183)
    static let disc = adaptive(0xE0EBD9, 0x304D40)
    static let sidebarTop = adaptive(0x21362E, 0x12201C)
    static let sidebarBottom = adaptive(0x1A2B24, 0x0D1714)

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}
