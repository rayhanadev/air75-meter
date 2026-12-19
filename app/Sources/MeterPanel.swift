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
            // Draw in points at the popover's native size. The case spans 16
            // key pitches plus its rim. Only the top row has physical strips.
            context.scaleBy(x: size.width / 280, y: size.height / 111)
            let panel = Path(roundedRect: CGRect(x: 0, y: 0, width: 280, height: 111), cornerRadius: 13)
            context.fill(panel, with: .color(Color(red: 0.065, green: 0.078, blue: 0.095)))
            let board = Path(roundedRect: CGRect(x: 39, y: 14.5, width: 202, height: 82), cornerRadius: 7)
            context.fill(board, with: .color(Color(white: 0.18)))
            context.stroke(board, with: .color(.white.opacity(0.26)), lineWidth: 1)
            let pitch: CGFloat = 12
            for (row, widths) in Self.rows.enumerated() {
                var x: CGFloat = 44
                for (i, width) in widths.enumerated() {
                    let y = 19.5 + CGFloat(row) * pitch
                    let rect = CGRect(x: x, y: y, width: width * pitch, height: pitch).insetBy(dx: 0.8, dy: 0.8)
                    let cap: Color
                    switch (row, i) {
                    case (0, 0): cap = Color(red: 0.39, green: 0.82, blue: 0.71)
                    case (0, 14): cap = Color(red: 0.98, green: 0.78, blue: 0.37)
                    default:
                        let modifier = row == 0 || i == widths.count - 1 || (row == 4 && i == 12)
                            || (row == 5 ? width != 6.25 : width > 1)
                        cap = modifier ? Color(red: 0.45, green: 0.48, blue: 0.52)
                                       : Color(red: 0.71, green: 0.74, blue: 0.77)
                    }
                    let key = Path(roundedRect: rect, cornerRadius: 2.5)
                    let face = Path(roundedRect: rect.insetBy(dx: 0.3, dy: 0.6).offsetBy(dx: 0, dy: -0.4),
                                    cornerRadius: 2.3)
                    context.fill(key, with: .color(cap.opacity(0.6)))
                    context.fill(face, with: .color(cap))
                    x += width * pitch
                }
            }
            let knob = CGRect(x: 225, y: 20.5, width: 10, height: 10)
            context.fill(Path(ellipseIn: knob), with: .color(Color(red: 0.98, green: 0.35, blue: 0.21)))

            // The callouts mirror each short strip at a readable size.
            let colors = theme.colors
            for side in 0...1 {
                let level = side == 0 ? levels.left : levels.right
                let stripX: CGFloat = side == 0 ? 41 : 237.5
                let barX: CGFloat = side == 0 ? 11 : 257
                let line = CGRect(x: side == 0 ? 26 : 241, y: 25, width: 13, height: 1)
                context.fill(Path(line), with: .color(.white.opacity(0.42)))
                for i in 0..<10 {
                    let index = levels.microphone ? i : 9 - i
                    let color = index < level ? colors[index] : Color(white: 0.24)
                    let led = CGRect(x: stripX, y: 20.5 + CGFloat(i), width: 1.5, height: 1)
                    context.fill(Path(led), with: .color(color))
                    let rect = CGRect(x: barX, y: 15 + CGFloat(i) * 8.25, width: 12, height: 6.75)
                    let lamp = Path(roundedRect: rect, cornerRadius: 1.75)
                    if index < level {
                        context.drawLayer { glow in
                            glow.addFilter(.shadow(color: color.opacity(0.45), radius: 3))
                            glow.fill(lamp, with: .color(color))
                        }
                    } else {
                        context.fill(lamp, with: .color(.white.opacity(0.10)))
                    }
                }
            }
        }
        .aspectRatio(280 / 111, contentMode: .fit)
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
        if !reading.connected { return "Waiting for keyboard" }
        if reading.capsPaused { return "Paused for Caps Lock" }
        return reading.microphone ? "Microphone" : "Stereo output"
    }
    var body: some View {
        VStack(spacing: 11) {
            HStack(spacing: 9) {
                Circle().fill(reading.connected && controller.running && !reading.error && !reading.capsPaused ? .green : Color.secondary)
                    .frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 1) {
                    Text(reading.connected ? reading.device : "Air75 V3").font(.headline)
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
