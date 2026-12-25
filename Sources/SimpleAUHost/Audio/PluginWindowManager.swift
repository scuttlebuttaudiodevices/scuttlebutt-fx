import Foundation
import AppKit
import AudioToolbox
import SwiftUI
import CAudioCore

@MainActor
public final class PluginWindowManager {
    private var windows: [UUID: NSWindow] = [:]
    private var savedFrames: [UUID: NSRect] = [:]
    private let pluginManager: AUPluginManager

    public init(pluginManager: AUPluginManager) {
        self.pluginManager = pluginManager
    }

    public func openWindow(for slotID: UUID, title: String, audioUnit: AUAudioUnit, floating: Bool = true) {
        if let existing = windows[slotID] {
            existing.title = title
            existing.level = floating ? .floating : .normal
            existing.makeKeyAndOrderFront(nil)
            return
        }

        Task { @MainActor [weak self] in
            guard let self = self else { return }
            let vc = await self.pluginManager.loadViewController(for: audioUnit)

            if let existing = self.windows[slotID] {
                existing.makeKeyAndOrderFront(nil)
                return
            }

            let window = NSWindow(
                contentRect: NSRect(x: 200, y: 200, width: 520, height: 340),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = title
            window.isReleasedWhenClosed = false
            window.level = floating ? .floating : .normal
            window.contentViewController = vc
            window.contentMinSize = NSSize(width: 360, height: 220)

            let preferred = vc.preferredContentSize
            let fitting = vc.view.fittingSize
            let width = max(420, preferred.width > 10 ? preferred.width : fitting.width)
            let height = max(280, preferred.height > 10 ? preferred.height : fitting.height)
            window.setContentSize(NSSize(width: width, height: height))

            self.presentWindow(window, slotID: slotID)
        }
    }

    public func openBuiltInWindow(
        for slotID: UUID,
        processor: BuiltInDSPProcessor,
        floating: Bool = true,
        onParameterChange: @escaping () -> Void
    ) {
        if let existing = windows[slotID] {
            existing.title = "\(processor.displayName) (Built-In)"
            existing.level = floating ? .floating : .normal
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let contentSize: NSSize
        let rootView: AnyView
        switch processor.dspType {
        case .denoiser:
            contentSize = NSSize(width: 560, height: 470)
            rootView = AnyView(ThemedPopOutHost { DenoiserView(processor: processor, isDocked: false, onChange: onParameterChange) })
        case .dynamicEQ:
            contentSize = NSSize(width: 600, height: 520)
            rootView = AnyView(ThemedPopOutHost { DynamicEQView(processor: processor, isDocked: false, onChange: onParameterChange) })
        case .busCompressor:
            contentSize = NSSize(width: 560, height: 450)
            rootView = AnyView(ThemedPopOutHost { BusCompressorView(processor: processor, isDocked: false, onChange: onParameterChange) })
        case .monoUtility:
            contentSize = NSSize(width: 520, height: 450)
            rootView = AnyView(ThemedPopOutHost { MonoUtilityView(processor: processor, isDocked: false, onChange: onParameterChange) })
        @unknown default:
            return
        }

        let hosting = NSHostingController(rootView: rootView.environmentObject(ScuttlebuttThemeStore.shared))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "\(processor.displayName) (Built-In)"
        window.isReleasedWhenClosed = false
        window.level = floating ? .floating : .normal
        window.contentViewController = hosting
        window.contentMinSize = NSSize(width: contentSize.width * 0.85, height: contentSize.height * 0.85)
        window.setContentSize(contentSize)

        presentWindow(window, slotID: slotID)
    }

    private func presentWindow(_ window: NSWindow, slotID: UUID) {
        if let saved = savedFrames[slotID] {
            window.setFrame(saved, display: false)
        } else {
            window.center()
        }

        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] note in
            guard let closedWindow = note.object as? NSWindow else { return }
            Task { @MainActor in
                self?.savedFrames[slotID] = closedWindow.frame
            }
        }

        windows[slotID] = window
        window.makeKeyAndOrderFront(nil)
    }

    public func closeWindow(for slotID: UUID) {
        guard let window = windows.removeValue(forKey: slotID) else { return }
        savedFrames[slotID] = window.frame
        window.close()
    }

    public func closeAll() {
        for (id, window) in windows {
            savedFrames[id] = window.frame
            window.close()
        }
        windows.removeAll()
    }
}
