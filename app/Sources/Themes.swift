import SwiftUI

/// Raw values are shared by USB and Bluetooth. Keep the palette order stable.
enum MeterTheme: Int, CaseIterable, Identifiable {
    case classic, sunset, vignette, dusk, spectrum, spotlight, amber, aurora, rayRed, ember
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .classic: return "Classic"
        case .sunset: return "Sunset"
        case .vignette: return "Vignette"
        case .dusk: return "Dusk"
        case .spectrum: return "Spectrum"
        case .spotlight: return "Spotlight"
        case .amber: return "Amber"
        case .aurora: return "Aurora"
        case .rayRed: return "Raycast Red"
        case .ember: return "Ember"
        }
    }

    // The previews and firmware share the same 10 × 10 RGB samples.
    private static let palettes: [[Color]] = {
        guard let url = Bundle.main.url(forResource: "Palettes", withExtension: "rgb"),
              let data = try? Data(contentsOf: url), data.count == allCases.count * 30 else {
            return allCases.map { _ in Array(repeating: Color.secondary, count: 10) }
        }
        return allCases.map { theme in
            (0..<10).map { level in
                let i = theme.rawValue * 30 + level * 3
                return Color(red: Double(data[i]) / 127, green: Double(data[i+1]) / 127,
                             blue: Double(data[i+2]) / 127)
            }
        }
    }()
    var colors: [Color] { Self.palettes[rawValue] }
}

struct ThemeSettings: View {
    @ObservedObject var controller: Controller
    let firmware: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .firstTextBaseline) {
                Text("Sidelight colors").font(.headline)
                Spacer()
                Text("Quiet to loud").font(.callout).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 10) {
                ForEach(MeterTheme.allCases) { theme in
                    let selected = controller.theme == theme
                    Button { controller.theme = theme } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 3) {
                                ForEach(0..<10, id: \.self) { i in
                                    RoundedRectangle(cornerRadius: 2.5)
                                        .fill(theme.colors[i])
                                        .frame(height: 13)
                                }
                            }
                            .padding(5)
                            .background(Color(white: 0.1), in: RoundedRectangle(cornerRadius: 7))
                            HStack {
                                Text(theme.title).font(.system(size: 13, weight: .medium))
                                Spacer()
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.4))
                            }
                            .padding(.horizontal, 2)
                        }
                        .padding(9)
                        .background(selected ? Color.accentColor.opacity(0.08) : Color(nsColor: .controlBackgroundColor),
                                    in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.09),
                                          lineWidth: selected ? 1.8 : 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(theme.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            HStack(spacing: 4) {
                Text(controller.reading.capsPaused ? "Turn off Caps Lock to preview." : "Colors affect both bars.")
                Button("Update firmware…", action: firmware).buttonStyle(.link).foregroundStyle(Color.accentColor)
                Spacer()
                Button("Test colors", action: controller.engine.previewColors)
                    .disabled(!controller.running || !controller.reading.connected ||
                              controller.reading.capsPaused || controller.reading.error)
                    .help("Preview all ten lights for two seconds. Connect by USB or Bluetooth with Caps Lock off.")
            }
            .font(.callout).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }
}
