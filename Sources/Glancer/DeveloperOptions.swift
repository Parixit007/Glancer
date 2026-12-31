import AppKit

/// Environment switches for development and for taking the README's pictures. See CONTRIBUTING.md.
@MainActor
enum DeveloperOptions {
    /// `GLANCER_DEMO=1` swaps the camera for a drawing: for development and screenshots without a camera.
    /// `denied`, `none`, `failed` and `starting` instead of `1` show what those problems look like.
    nonisolated static let isDemo = demo != nil
    /// `GLANCER_DEMO=moving` sends the drawing through the same steps as a camera's frames, thirty times a second.
    nonisolated static let demoMoves = demo == "moving"
    nonisolated private static let demo = ProcessInfo.processInfo.environment["GLANCER_DEMO"]

    nonisolated static var demoState: CameraController.State {
        switch demo {
        case "denied": .denied
        case "none": .noCamera
        case "failed": .failed("Its lid or shutter is closed.")
        case "starting": .starting
        default: .running
        }
    }

    /// `GLANCER_PIN_CONTROLS=1` shows the controls without pointing at the mirror.
    static let pinsControls = ProcessInfo.processInfo.environment["GLANCER_PIN_CONTROLS"] == "1"

    /// `GLANCER_OPEN=mirror`, `settings:<pane>` or `update` opens that window at launch. `install-update` also installs it.
    static func run(coordinator: MirrorCoordinator, updater: Updater, openSettings: @escaping (SettingsPane) -> Void, openUpdate: @escaping () -> Void) {
        guard let request = ProcessInfo.processInfo.environment["GLANCER_OPEN"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if request.hasPrefix("settings") {
                openSettings(request.split(separator: ":").last.flatMap { SettingsPane(rawValue: String($0)) } ?? .general)
            } else if request == "mirror" {
                coordinator.open()
                if let path = ProcessInfo.processInfo.environment["GLANCER_SAVE_VIEW"] { saveView(of: coordinator, to: path) }
            } else if request.hasSuffix("update") {
                Task {
                    await updater.look(asked: true)
                    openUpdate()
                    if request == "install-update" { await updater.install() }
                }
            }
        }
    }

    /// `GLANCER_SAVE_VIEW=<file.png>` draws the open mirror, popover arrow included, into a file.
    /// It draws Glancer's own view, so it needs no screen-recording permission. Glass effects are left out.
    private static func saveView(of coordinator: MirrorCoordinator, to path: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard let content = coordinator.window?.contentView else { return }
            let view = content.superview ?? content
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
}
