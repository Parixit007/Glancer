import AppKit
import GlancerCore
import SwiftUI

/// "A new version is available", with one button to install it.
struct UpdateView: View {
    @ObservedObject var updater: Updater
    let icon: NSImage
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(nsImage: icon)
            VStack(alignment: .leading, spacing: 6) {
                Text("A new version is available").font(.headline)
                if let release = updater.available {
                    Text("Glancer \(release.version.description) is out. You have \(Analytics.appVersion).").foregroundStyle(.secondary)
                    Button("What's new?") { NSWorkspace.shared.open(release.page) }.buttonStyle(.link)
                }
                Group {
                    if case let .failed(reason) = updater.state {
                        Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    } else {
                        Text("Glancer closes for a moment and opens again by itself. macOS may ask for the camera again.").foregroundStyle(.secondary)
                    }
                }
                .font(.callout).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                HStack(spacing: 10) {
                    if updater.state == .installing {
                        ProgressView().controlSize(.small)
                        Text("Installing…").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Later") { updater.putOff(); close() }.keyboardShortcut(.cancelAction)
                    InstallButton(updater: updater).keyboardShortcut(.defaultAction)
                }
                .disabled(updater.state == .installing)
                .padding(.top, 10)
            }
        }
        .padding(20).padding(.top, 14)
        .frame(width: 440)
        .ignoresSafeArea() // the invisible title bar would push the buttons down
    }
}

private struct InstallButton: View {
    @ObservedObject var updater: Updater
    var body: some View {
        Button(updater.available?.canInstall == false ? "Get It from GitHub" : "Install and Reopen") { Task { await updater.install() } }
    }
}

/// The Updates row in Settings.
struct UpdateSettings: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var updater: Updater

    var body: some View {
        Toggle("Look for new versions once a day", isOn: $preferences.looksForUpdates)
        HStack(spacing: 8) {
            if let release = updater.available {
                Text("Glancer \(release.version.description) is available.")
                InstallButton(updater: updater).disabled(updater.state == .installing)
            } else {
                Button("Look Now") { Task { await updater.look(asked: true) } }.disabled(updater.state == .checking)
                if updater.state == .upToDate { Text("You have the newest version.").foregroundStyle(.secondary) }
            }
            if updater.state == .checking || updater.state == .installing { ProgressView().controlSize(.small) }
        }
        if case let .failed(reason) = updater.state {
            Text(reason).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
    }
}
