import ServiceManagement
import SwiftUI
import GlancerCore

struct LoginToggle: View {
    @ViewState private var isOn = SMAppService.mainApp.status == .enabled
    @ViewState private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Open at login", isOn: Binding(get: { isOn }, set: set))
            if let problem { Text(problem).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        }
        // It can also be changed in System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .onAppear(perform: refresh)
    }

    private func set(_ on: Bool) {
        problem = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = error.localizedDescription
        }
        refresh()
    }

    private func refresh() {
        let status = SMAppService.mainApp.status
        isOn = status == .enabled
        if status == .requiresApproval {
            problem = "Allow Glancer in System Settings, under Login Items."
        } else if isOn {
            problem = nil
        }
    }
}

/// Click, then press the keys.
struct ShortcutField: View {
    @Binding var shortcut: Shortcut?
    @ViewState private var recording = false
    @ViewState private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button { recording ? stop() : start() } label: {
                Text(recording ? "Press the keys…" : shortcut?.display ?? "Record").frame(minWidth: 104)
            }
            if shortcut != nil, !recording {
                Button { shortcut = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove the shortcut").accessibilityLabel("Remove the shortcut")
            }
        }
        .onDisappear(perform: stop)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
    }

    private func start() {
        recording = true
        HotKey.shared.isPaused = true // or pressing the current shortcut would open the mirror instead
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let pressed = Shortcut(event: event)
            if event.keyCode == 53, pressed.modifiers.isEmpty {
                stop()
            } else if pressed.isUsable {
                shortcut = pressed
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        guard recording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        HotKey.shared.isPaused = false
    }
}
