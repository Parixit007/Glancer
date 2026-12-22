import SwiftUI

struct WelcomeView: View {
    @ObservedObject var preferences: Preferences
    let analytics: Analytics
    let start: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: preferences.appIcon.nsImage(size: 96))
            VStack(spacing: 6) {
                Text("Check yourself before the call").font(.title.weight(.semibold))
                Text(NotchTrigger.isAvailable
                    ? "Click the Glancer icon in your menu bar, or the notch, to see your camera. Click away and it's gone."
                    : "Click the Glancer icon in your menu bar to see your camera. Click away and it's gone.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 14) {
                GridRow {
                    Text("Show the mirror as:").gridColumnAlignment(.trailing)
                    Picker("Show the mirror as", selection: $preferences.presentation) {
                        Text("Popover").tag(Presentation.popover)
                        Text("Floating Window").tag(Presentation.window)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                GridRow {
                    Text("Keyboard shortcut:")
                    ShortcutField(shortcut: $preferences.shortcut)
                }
                GridRow {
                    Text("Startup:")
                    LoginToggle()
                }
                if analytics.isAvailable {
                    GridRow {
                        Text("Help improve Glancer:")
                        VStack(alignment: .leading, spacing: 6) { ShareUsageToggle(preferences: preferences, analytics: analytics) }
                    }
                }
            }
            VStack(spacing: 8) {
                Button("Open the mirror", action: start).buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                Text("macOS will ask to use the camera. The picture never leaves your Mac.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(28)
        .frame(width: 500)
    }
}
