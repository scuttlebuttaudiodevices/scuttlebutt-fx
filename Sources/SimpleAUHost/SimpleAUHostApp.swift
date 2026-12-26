import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var sessionManager: HostSessionManager?
    var openMainWindow: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        Task { @MainActor in
            sessionManager?.stopEngine()
            sessionManager?.windowManager.closeAll()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openMainWindow?()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        return true
    }
}

@main
struct SimpleAUHostApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @StateObject private var session = HostSessionManager()
    @StateObject private var theme = ScuttlebuttThemeStore.shared

    @MainActor
    private func showMainWindow() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        Window("Scuttlebutt FX", id: "main") {
            ContentView(session: session)
                .environmentObject(theme)
                .frame(minWidth: 440, minHeight: 620)
                .preferredColorScheme(theme.finish.isDark ? .dark : .light)
                .onAppear {
                    appDelegate.sessionManager = session
                    appDelegate.openMainWindow = {
                        Task { @MainActor in
                            showMainWindow()
                        }
                    }
                }
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(before: .windowArrangement) {
                Button("Show Scuttlebutt FX") {
                    showMainWindow()
                }
                .keyboardShortcut("1", modifiers: .command)
                Divider()
            }

            CommandGroup(replacing: .newItem) {
                Button("New Session") {
                    session.resetToDefaultSession()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("Open Session...") {
                    session.openSessionWithPanel()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("Save Session...") {
                    session.saveSessionWithPanel()
                }
                .keyboardShortcut("s", modifiers: .command)
            }

            CommandMenu("Audio") {
                Button(session.isEngineRunning ? "Stop Audio Engine" : "Start Audio Engine") {
                    session.toggleEngine()
                }
                .keyboardShortcut("e", modifiers: .command)

                Button("Play / Pause Deck 1") {
                    session.transport.triggerPlayPause(deck: .deck1)
                }
                .keyboardShortcut("1", modifiers: [.command, .shift])

                Button("Play / Pause Deck 2") {
                    session.transport.triggerPlayPause(deck: .deck2)
                }
                .keyboardShortcut("2", modifiers: [.command, .shift])

                Menu("Era Presets") {
                    ForEach(ScuttlebuttEraPreset.allCases) { preset in
                        if preset == .bigBandDefault {
                            Button(preset.displayName) {
                                session.loadPreset(preset)
                            }
                            .keyboardShortcut("b", modifiers: [.command, .shift])
                        } else {
                            Button(preset.displayName) {
                                session.loadPreset(preset)
                            }
                        }
                    }
                }

                Menu("Enclosure Finish") {
                    ForEach(ScuttlebuttFinish.allCases) { finish in
                        Button {
                            theme.finish = finish
                        } label: {
                            HStack {
                                Text(finish.displayName)
                                if theme.finish == finish {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }

                Button("Refresh Audio Devices") {
                    session.refreshDevices()
                }
                .keyboardShortcut("r", modifiers: .command)

                Divider()

                if session.isDriverInstalledOnDisk {
                    Button("Uninstall Scuttlebutt Audio FX 4ch Driver...") {
                        session.uninstallVirtualDriver()
                    }
                } else {
                    Button("Install Scuttlebutt Audio FX 4ch Driver...") {
                        session.installVirtualDriver()
                    }
                }
            }
        }

        MenuBarExtra(
            "Scuttlebutt FX",
            systemImage: session.isEngineRunning ? "waveform.circle.fill" : "waveform.circle"
        ) {
            Text(
                session.isEngineRunning
                    ? (session.masterBypass ? "Engine ON · FX Bypassed" : "Engine ON · FX Active")
                    : "Engine OFF"
            )
            Divider()

            Button("Show Scuttlebutt FX") {
                showMainWindow()
            }
            Divider()

            Button(session.isEngineRunning ? "Stop Audio Engine" : "Start Audio Engine") {
                session.toggleEngine()
            }
            Button("Play / Pause Deck 1") {
                session.transport.triggerPlayPause(deck: .deck1)
            }
            Button("Play / Pause Deck 2") {
                session.transport.triggerPlayPause(deck: .deck2)
            }
            Button(session.masterBypass ? "Resume All Effects" : "Bypass All Effects") {
                session.masterBypass.toggle()
            }
            Menu("Era Presets") {
                ForEach(ScuttlebuttEraPreset.allCases) { preset in
                    Button(preset.displayName) {
                        session.loadPreset(preset)
                    }
                }
            }
            Divider()

            Button("Quit Scuttlebutt FX") {
                NSApp.terminate(nil)
            }
        }
    }
}
