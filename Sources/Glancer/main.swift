import AppKit

// `Glancer --write-iconset <folder>` draws the app icon's files and exits. The build script uses it.
if let flag = CommandLine.arguments.firstIndex(of: "--write-iconset"), CommandLine.arguments.count > flag + 1 {
    do {
        try AppIcon.writeIconset(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
        exit(1)
    }
}

// `Glancer --write-icon-sheet <file.png>` draws every app icon on one picture.
if let flag = CommandLine.arguments.firstIndex(of: "--write-icon-sheet"), CommandLine.arguments.count > flag + 1 {
    try? AppIcon.sheet().pngData().write(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
