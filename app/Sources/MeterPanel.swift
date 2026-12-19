import SwiftUI

/// A miniature of the ANSI layout. Only the two strips change with the music.
struct LiveKeyboard: View {
    let levels: StereoLevels
    let theme: MeterTheme
    static let rows: [[CGFloat]] = [
        Array(repeating: 1, count: 15),
        Array(repeating: 1, count: 13) + [2, 1],
        [1.5] + Array(repeating: 1, count: 12) + [1.5, 1],
        [1.75] + Array(repeating: 1, count: 11) + [2.25, 1],
        [2.25] + Array(repeating: 1, count: 10) + [1.75, 1, 1],
        [1.25, 1.25, 1.25, 6.25, 1, 1, 1, 1, 1, 1]
    ]

    var body: some View {
        Canvas { context, size in
            let w = size.width / 19, h = size.height / 7.5
            let dark = Color(red: 0.083, green: 0.097, blue: 0.115)
            let body = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 13)
            context.fill(body, with: .color(dark))
            context.stroke(body, with: .color(.white.opacity(0.12)), lineWidth: 1)
            for (row, widths) in Self.rows.enumerated() {
                var x = 1.5 * w
                for (i, width) in widths.enumerated() {
                    let y = (CGFloat(row) + 0.75) * h
                    let key = CGRect(x: x, y: y, width: width*w, height: h).insetBy(dx: 1.2, dy: 1.2)
                    let accent = row == 0 && i == 0 || row == 3 && i == 12
                    let cap = accent ? Color(red: 0.75, green: 0.8, blue: 0.83) :
                        Color(white: (width > 1 || row == 0 || i == widths.count-1) ? 0.43 : 0.30)
                    context.fill(Path(roundedRect: key, cornerRadius: 2.7), with: .color(cap))
                    x += width*w
                }
            }
            let knob = CGRect(x: 16.5*w + 2, y: 0.75*h + 2, width: w - 4, height: h - 4)
            context.fill(Path(ellipseIn: knob), with: .color(Color(red: 0.98, green: 0.35, blue: 0.21)))
            let step = (h*6 - 2)/10
            let colors = theme.colors
            for side in 0...1 {
                let level = side == 0 ? levels.left : levels.right
                for i in 0..<10 {
                    let index = levels.microphone ? i : 9 - i
                    let x = (side == 0 ? 0.52 : 17.92) * w
                    let r = CGRect(x: x, y: 0.75*h + 2 + CGFloat(i)*step, width: 0.56*w, height: step-1.5)
                    let lamp = Path(roundedRect: r, cornerRadius: 1.5)
                    let color = colors[index]
                    if index < level {
                        context.drawLayer { glow in
                            glow.addFilter(.shadow(color: color.opacity(0.45), radius: 3))
                            glow.fill(lamp, with: .color(color))
                        }
                    } else {
                        context.fill(lamp, with: .color(.white.opacity(0.09)))
                    }
                }
            }
        }
        .aspectRatio(19 / 7.5, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(levels.microphone ? "Microphone" : "Stereo levels")
        .accessibilityValue("Left \(levels.left), right \(levels.right) out of 10")
    }
}

struct MeterPanel: View {
    @ObservedObject var controller: Controller
    @ObservedObject var installer: FirmwareInstaller
    let open: (SettingsPage?) -> Void
    private var reading: MeterReading { controller.reading }
    private var levels: StereoLevels {
        guard controller.running else { return StereoLevels() }
        return StereoLevels(left: reading.left, right: reading.right, microphone: reading.microphone)
    }
    private var status: String {
        if installer.writing { return "Updating firmware" }
        if !controller.running { return "Paused" }
        if reading.error { return "Check setup" }
        if !reading.connected { return "Waiting for Bluetooth" }
        return reading.microphone ? "Microphone" : "Stereo output"
    }
    var body: some View {
        VStack(spacing: 11) {
            HStack(spacing: 9) {
                Circle().fill(reading.connected && controller.running && !reading.error ? .green : Color.secondary)
                    .frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Air75 V3").font(.headline)
                    Text(status).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: controller.toggle) {
                    Image(systemName: controller.running ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(installer.writing)
                .accessibilityLabel(controller.running ? "Pause" : "Resume")
                .help(controller.running ? "Pause" : "Resume")
            }
            LiveKeyboard(levels: levels, theme: controller.theme)
                .frame(width: 280, height: 111)
            if installer.writing {
                Button("View update progress…") { open(.firmware) }
            } else if controller.running {
                Text(reading.status)
                    .font(.callout).foregroundStyle(reading.error ? Color.orange : .secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                if reading.needsAccess || reading.error {
                    Button("Review permissions…") { open(.general) }
                } else if !reading.connected {
                    Button("Set up keyboard…") { open(.firmware) }
                }
            }
            Divider()
            HStack(spacing: 12) {
                Button { open(nil) } label: { Label("Settings…", systemImage: "gearshape") }
                    .keyboardShortcut(",")
                Spacer()
                Button { open(.themes) } label: {
                    Label(controller.theme.title, systemImage: "paintpalette")
                }.help("Change sidelight colors")
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                    .help("Quit Air75 Meter").accessibilityLabel("Quit Air75 Meter")
                    .keyboardShortcut("q").disabled(installer.writing)
            }
            .buttonStyle(.borderless).foregroundStyle(.primary).font(.callout)
        }
        .padding(15)
        .frame(width: 310)
        .fixedSize(horizontal: true, vertical: true)
    }
}
