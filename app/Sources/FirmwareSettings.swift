import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct FirmwareSettings: View {
    @ObservedObject var installer: FirmwareInstaller
    @State private var restore = false
    @State private var source: URL?
    @State private var backedUp = false
    @State private var confirm = false

    private var action: String { restore ? "Restore NuPhy firmware" : "Install Air75 Meter firmware" }
    private var configurable: Bool { installer.state == .idle || installer.state == .failed }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "keyboard").font(.system(size: 28))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("NuPhy Air75 V3 ANSI").font(.headline)
                        Text("Requires USB and firmware 2.0.2.8").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Link("Setup guide", destination: URL(string: "https://github.com/rayhanadev/air75-meter/blob/main/docs/HARDWARE.md")!)
                }
                if installer.state != .success && !installer.writing {
                    Picker("Firmware", selection: $restore) {
                        Text("Air75 Meter").tag(false)
                        Text("NuPhy original").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .disabled(!configurable)
                    .onChange(of: restore) { _, _ in invalidate() }
                }
            }
            if installer.writing {
                Section("Keep the keyboard connected and your Mac awake") {
                    ProgressView(value: installer.progress)
                    Text(installer.message).monospacedDigit()
                }
            } else if installer.state == .success {
                Section {
                    Label(installer.message, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(installer.restoredOriginal ? "The meter is paused. The sidelights now use NuPhy’s built-in effects." :
                        "Stay on USB or switch to Bluetooth. Turn off Caps Lock, play audio and pick a palette in Themes.")
                    Button("Done") { invalidate() }
                }
            } else {
                Section {
                    Text("Back up your settings in NuPhyIO. Quit other keyboard utilities and connect only this keyboard by USB in wired mode.")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text(source?.lastPathComponent ?? "Download from NuPhy")
                            .lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if source != nil { Button("Use download") { source = nil; invalidate() } }
                        Button("Choose file…") { chooseFile() }
                    }.disabled(!configurable)
                }
                Section {
                    switch installer.state {
                    case .checking:
                        HStack {
                            ProgressView().controlSize(.small)
                            Text(installer.message)
                            Spacer()
                            Button("Cancel") { invalidate() }
                        }
                    case .ready:
                        Label(installer.message, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Toggle("I have the ANSI layout and a settings backup.", isOn: $backedUp)
                            .toggleStyle(.checkbox)
                        HStack {
                            Button("Cancel") { invalidate() }
                            Spacer()
                            Button(action + "…") { confirm = true }
                                .buttonStyle(.borderedProminent)
                                .disabled(!backedUp)
                        }
                    default:
                        if installer.state == .failed {
                            Text(installer.message).foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack {
                            Text("No changes until you confirm installation.")
                                .font(.callout).foregroundStyle(.secondary)
                            Spacer()
                            Button("Check keyboard") { installer.prepare(from: source, restore: restore) }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                } footer: {
                    Text("Experimental. An incompatible image or interrupted update can disable the keyboard. Never disconnect it during installation.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .alert(action + "?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) {}
            Button(restore ? "Restore" : "Install", role: .destructive) {
                if backedUp && installer.state == .ready { installer.install() }
            }
        } message: {
            Text("This replaces the firmware on your wired Air75 V3 ANSI. Keep it connected until the keyboard restarts and the app verifies it. If interrupted, the keyboard may stop working.")
        }
    }

    private func invalidate() {
        installer.reset()
        backedUp = false
        confirm = false
    }
    private func chooseFile() {
        let picker = NSOpenPanel()
        picker.title = "Choose original Air75 V3 ANSI firmware"
        picker.allowedContentTypes = [.zip, UTType(filenameExtension: "bin") ?? .data]
        picker.allowsMultipleSelection = false
        picker.canChooseDirectories = false
        if picker.runModal() == .OK, let url = picker.url {
            source = url
            invalidate()
        }
    }
}
