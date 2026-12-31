import AppKit
import GlancerCore
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, mirror, camera, snaps, icons, about

    var id: String { rawValue }
    var title: String { self == .camera ? "Camera & Mic" : rawValue.capitalized }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .mirror: "macwindow"
        case .camera: "web.camera"
        case .snaps: "photo.stack"
        case .icons: "app.dashed"
        case .about: "info.circle"
        }
    }
}

/// The Settings window: a row of tabs in the toolbar, and a window that grows and shrinks to fit each one.
@MainActor
final class SettingsWindow: NSWindow {
    private let tabs = SettingsTabs()

    init(coordinator: MirrorCoordinator, status: AppStatus, analytics: Analytics, updater: Updater) {
        super.init(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        toolbarStyle = .preference
        let preferences = coordinator.preferences
        tabs.tabStyle = .toolbar
        for pane in SettingsPane.allCases {
            let view = switch pane {
            case .general: AnyView(GeneralPane(preferences: preferences, status: status, updater: updater))
            case .mirror: AnyView(MirrorPane(preferences: preferences))
            case .camera: AnyView(CameraPane(preferences: preferences, camera: coordinator.camera, mic: coordinator.mic))
            case .snaps: AnyView(SnapsPane(preferences: preferences))
            case .icons: AnyView(IconsPane(preferences: preferences))
            case .about: AnyView(AboutPane(preferences: preferences, analytics: analytics, looksOnline: updater.isAvailable))
            }
            let page = NSHostingController(rootView: view.frame(width: 580).fixedSize(horizontal: false, vertical: true))
            page.sizingOptions = .preferredContentSize
            page.title = pane.title
            let item = NSTabViewItem(viewController: page)
            item.label = pane.title
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: nil)
            tabs.addTabViewItem(item)
        }
        contentViewController = tabs
        center()
    }

    func show(_ pane: SettingsPane?, avoiding mirror: NSWindow?) {
        if let pane, let index = SettingsPane.allCases.firstIndex(of: pane) { tabs.selectedTabViewItemIndex = index }
        tabs.fitWindow(animated: false)
        // The mirror may float above everything, so don't open underneath it.
        if !isVisible, let mirror, mirror.frame.intersects(frame), let area = (mirror.screen ?? NSScreen.main)?.visibleFrame {
            setFrame(ScreenSpot.frame(for: frame.size, avoiding: mirror.frame, in: area), display: false)
        }
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }
}

private final class SettingsTabs: NSTabViewController {
    private var sizeWatch: NSKeyValueObservation?

    override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        super.tabView(tabView, didSelect: item)
        view.window?.title = item?.label ?? "Settings"
        // Rows come and go inside a tab too, for example when switching to a floating window.
        sizeWatch = item?.viewController?.observe(\.preferredContentSize) { [weak self] _, _ in
            DispatchQueue.main.async { self?.fitWindow(animated: true) }
        }
        fitWindow(animated: true)
    }

    /// Fits the window to the tab, keeping its top edge still.
    func fitWindow(animated: Bool) {
        guard let window = view.window, let page = tabView.selectedTabViewItem?.viewController else { return }
        let content = page.view.fittingSize
        guard content.width > 1, content.height > 1 else { return }
        let size = window.frameRect(forContentRect: NSRect(origin: .zero, size: content)).size
        guard abs(size.height - window.frame.height) > 0.5 || abs(size.width - window.frame.width) > 0.5 else { return }
        let frame = NSRect(x: window.frame.midX - size.width / 2, y: window.frame.maxY - size.height, width: size.width, height: size.height)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.setFrame(frame, display: true, animate: animated && window.isVisible && !reduceMotion)
    }
}

// MARK: General

private struct GeneralPane: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var status: AppStatus
    let updater: Updater

    var body: some View {
        Page {
            Row("Keyboard shortcut") {
                ShortcutField(shortcut: $preferences.shortcut)
                if status.shortcutRefused { Warning("That shortcut is already used by macOS or another app. Try a different one.") }
                else { Note("Opens and closes the mirror from any app.") }
            }
            Row("Notch") {
                Toggle("Open by clicking the notch", isOn: $preferences.notchTrigger).disabled(!NotchTrigger.isAvailable)
                if !NotchTrigger.isAvailable { Note("None of your connected displays has a notch.") }
            }
            Rule()
            Row("Startup") { LoginToggle() }
            Row("Show Glancer in") {
                Toggle("The menu bar", isOn: Binding(get: { !preferences.hideMenuBarIcon }, set: { preferences.hideMenuBarIcon = !$0 }))
                    .disabled(!status.canHideMenuBarIcon && !preferences.hideMenuBarIcon)
                Toggle("The Dock", isOn: $preferences.showInDock)
                if preferences.hideMenuBarIcon, !status.canHideMenuBarIcon {
                    Warning("The menu bar icon is showing for now, because there is no other way to open Glancer.")
                } else if preferences.hideMenuBarIcon {
                    Note("To get back to these settings, open Glancer again from your Applications folder.")
                } else if !status.canHideMenuBarIcon {
                    Note("Set a shortcut or turn on the notch before hiding the menu bar icon.")
                }
            }
            if updater.isAvailable {
                Rule()
                Row("Updates") { UpdateSettings(preferences: preferences, updater: updater) }
            }
        }
    }
}

// MARK: Mirror

private struct MirrorPane: View {
    @ObservedObject var preferences: Preferences
    @ViewState private var screens = NSScreen.screens

    var body: some View {
        VStack(spacing: 0) {
            DeskPreview(preferences: preferences)
                .padding(.top, 20)
            Picker("Show the mirror as", selection: $preferences.presentation) {
                Text("Popover").tag(Presentation.popover)
                Text("Floating Window").tag(Presentation.window)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize().padding(.top, 16)
            if preferences.presentation == .popover { popover } else { window }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in screens = NSScreen.screens }
    }

    private var shape: some View {
        Row("Shape", alignment: .center) {
            HStack(spacing: 4) {
                ForEach(MirrorShape.allCases) { shape in
                    ShapeButton(shape: shape, isSelected: preferences.shape == shape) { preferences.shape = shape }
                }
            }
        }
    }

    private var border: some View {
        Row("Border") {
            HStack(spacing: 10) {
                Slider(value: $preferences.borderWidth, in: 0...12) { Text("Border") }.labelsHidden().frame(width: 220)
                ColorPicker("Border color", selection: Binding(
                    get: { Color(cgColor: preferences.borderColor.cgColor) },
                    set: { preferences.borderColor = RGBA($0) ?? preferences.borderColor }), supportsOpacity: false)
                    .labelsHidden().disabled(preferences.borderWidth == 0)
            }
            Toggle("Shadow", isOn: $preferences.windowShadow)
        }
    }

    private var popover: some View {
        Page {
            shape
            Row("Size") {
                Picker("Size", selection: Binding(get: { preferences.popoverSize }, set: { preferences.choose($0) })) {
                    ForEach(PopoverSize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                if preferences.popoverSize == .custom {
                    let size = preferences.size(in: .popover)
                    HStack(spacing: 10) {
                        Slider(value: Binding(get: { preferences.popoverWidth }, set: { preferences.popoverCustomWidth = $0.rounded() }), in: PopoverSize.customWidths) { Text("Custom size") }
                            .labelsHidden().frame(width: 220)
                        Text("\(Int(size.width)) × \(Int(size.height))").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                if preferences.shape == .rectangle { Toggle("Let the picture fill the arrow", isOn: $preferences.popoverFillsArrow) }
            }
            if preferences.shape != .rectangle { border }
            Row("Close it when") {
                Picker("Close it when", selection: $preferences.popoverClosing) { ForEach(PopoverClosing.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.radioGroup).labelsHidden()
                Note("Drag it away from the menu bar to keep it open.")
                if preferences.hideMenuBarIcon, !(NotchTrigger.isAvailable && preferences.notchTrigger) {
                    Note("While the menu bar icon is hidden there is nothing to hang it from, so it opens as a floating window.")
                }
            }
        }
    }

    private var window: some View {
        Page {
            shape
            if !preferences.shape.isSquare {
                Row("Proportions") {
                    Picker("Proportions", selection: $preferences.aspect) { ForEach(WindowAspect.allCases) { Text($0.title).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            if preferences.shape.usesCornerRadius {
                Row("Corners", alignment: .center) { Slider(value: $preferences.cornerRadius, in: 0...1) { Text("Corners") }.labelsHidden().frame(width: 220) }
            }
            border
            Rule()
            Row("Open it") {
                Picker("Open it", selection: $preferences.placement) {
                    ForEach(ScreenSpot.grid) { Text($0.title).tag($0) }
                    Divider()
                    Text(ScreenSpot.manual.title).tag(ScreenSpot.manual)
                }.labelsHidden().fixedSize()
                Picker("Display", selection: $preferences.display) {
                    Text("On the display I'm using").tag(DisplayChoice.withPointer)
                    Text("On the main display").tag(DisplayChoice.withMenuBar)
                    Divider()
                    ForEach(displays, id: \.uuid) { Text("On \($0.name)").tag(DisplayChoice.display(uuid: $0.uuid)) }
                }.labelsHidden().fixedSize().disabled(preferences.placement == .manual)
            }
            Row("While it's open") {
                Toggle("Keep it in front of other windows", isOn: $preferences.alwaysOnTop)
                Toggle("Close it when I click somewhere else", isOn: $preferences.closeOnClickAway)
            }
        }
    }

    private var displays: [(uuid: String, name: String)] {
        let names = DisplayNames.labels(for: screens.map { ($0.localizedName, $0.frame) })
        var list = zip(screens, names).map { (uuid: $0.uuid, name: $1) }
        if case let .display(uuid) = preferences.display, !list.contains(where: { $0.uuid == uuid }) {
            list.append((uuid, "a display that isn't connected"))
        }
        return list
    }
}

/// A small picture of the screen with the mirror on it. Drag the mirror to choose where it opens.
private struct DeskPreview: View {
    @ObservedObject var preferences: Preferences
    @ViewState private var dragged: CGSize?

    private let desk = CGSize(width: 356, height: 222)
    private let menuBar: CGFloat = 11
    private var isWindow: Bool { preferences.presentation == .window }
    /// A plain popover has an arrow and looks like macOS's own. Everything else has the chosen shape and border.
    private var isPlainPopover: Bool { !isWindow && preferences.shape == .rectangle }

    /// The mirror is drawn a little larger than life, so its shape is easy to see.
    private var mirrorSize: CGSize {
        let scale = desk.width / max(NSScreen.main?.frame.width ?? 1440, 1) * 1.25
        let size = isWindow
            ? preferences.aspect.size(area: preferences.windowArea, shape: preferences.shape, freeRatio: preferences.freeRatio)
            : preferences.size(in: .popover)
        return ScreenSpot.fit(CGSize(width: size.width * scale, height: size.height * scale), in: CGSize(width: 250, height: 176))
    }

    /// Where `spot` puts the mirror in this picture, y-down.
    private func frame(_ spot: ScreenSpot) -> CGRect {
        let area = CGRect(x: 0, y: 0, width: desk.width, height: desk.height - menuBar)
        let placed = spot.frame(for: mirrorSize, in: area, margin: 7)
        return CGRect(x: placed.minX, y: desk.height - placed.maxY, width: placed.width, height: placed.height)
    }

    var body: some View {
        let size = mirrorSize, icon = desk.width - 74
        // Like the real one, a wide popover moves aside to stay on the screen, but its arrow stays at the icon.
        let home = isWindow ? frame(preferences.placement) : CGRect(x: min(icon - size.width / 2, desk.width - 7 - size.width), y: menuBar + 6, width: size.width, height: size.height)
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.33, green: 0.45, blue: 0.86), Color(red: 0.62, green: 0.50, blue: 0.85), Color(red: 0.96, green: 0.66, blue: 0.62)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(spacing: 6) {
                ForEach([8.0, 16, 12, 12], id: \.self) { Capsule().fill(.white.opacity(0.75)).frame(width: $0, height: 3) }
                Spacer()
                Capsule().fill(.white).frame(width: 9, height: 5).padding(.trailing, 34)
                Capsule().fill(.white.opacity(0.75)).frame(width: 22, height: 3)
            }
            .padding(.horizontal, 9).frame(height: menuBar).background(.black.opacity(0.22))
            if NotchTrigger.isAvailable {
                UnevenRoundedRectangle(bottomLeadingRadius: 4, bottomTrailingRadius: 4).fill(.black)
                    .frame(width: 46, height: menuBar).offset(x: desk.width / 2 - 23)
            }
            if dragged != nil {
                ForEach(ScreenSpot.grid) { spot in
                    let target = frame(spot)
                    MirrorOutline(shape: preferences.shape, cornerRadius: preferences.cornerRadius)
                        .stroke(.white.opacity(spot == nearest(to: home) ? 0.95 : 0.35), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .frame(width: target.width, height: target.height).offset(x: target.minX, y: target.minY)
                }
            }
            if isPlainPopover {
                Triangle().fill(.white).frame(width: 14, height: 7).offset(x: icon - 7, y: home.minY - 6)
            }
            Image(decorative: DemoPicture.image, scale: 1).resizable().scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipShape(outline)
                .overlay(outline.stroke(border, lineWidth: isPlainPopover ? 2 : preferences.borderWidth * 0.6).clipShape(outline))
                .shadow(color: .black.opacity(isPlainPopover || preferences.windowShadow ? 0.35 : 0), radius: 5, y: 2)
                .contentShape(Rectangle())
                .offset(x: home.minX + (dragged?.width ?? 0), y: home.minY + (dragged?.height ?? 0))
                .gesture(DragGesture(minimumDistance: 2)
                    .onChanged { dragged = $0.translation }
                    .onEnded { _ in
                        if let spot = nearest(to: home) { preferences.placement = spot }
                        dragged = nil
                    }, including: isWindow ? .all : .none)
        }
        .frame(width: desk.width, height: desk.height)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.black.opacity(0.9), lineWidth: 3))
        .animation(.spring(duration: 0.3), value: preferences.placement)
        .animation(.spring(duration: 0.3), value: preferences.presentation)
        .help(isWindow ? "Drag the mirror to choose where it opens" : "")
        .accessibilityHidden(true) // the menus below do the same
    }

    private var outline: MirrorOutline {
        MirrorOutline(shape: preferences.shape, cornerRadius: isWindow ? preferences.cornerRadius : 0.12)
    }

    private var border: Color { isPlainPopover ? .white : Color(cgColor: preferences.borderColor.cgColor) }

    private func nearest(to home: CGRect) -> ScreenSpot? {
        guard let dragged else { return nil }
        let center = CGPoint(x: home.midX + dragged.width, y: home.midY + dragged.height)
        func distance(_ spot: ScreenSpot) -> CGFloat {
            let target = frame(spot)
            return hypot(target.midX - center.x, target.midY - center.y)
        }
        return ScreenSpot.grid.min { distance($0) < distance($1) }
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        Path { $0.addLines([CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]) }
    }
}

private struct ShapeButton: View {
    let shape: MirrorShape
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            MirrorOutline(shape: shape, cornerRadius: 0.35)
                .fill(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .frame(width: shape.isSquare ? 21 : 25, height: shape.isSquare ? 21 : 17)
                .frame(width: 38, height: 34)
                .background(RoundedRectangle(cornerRadius: 8).fill(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(0.06))))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(shape.title).accessibilityLabel(shape.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: Camera and microphone

private struct CameraPane: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var camera: CameraController
    @ObservedObject var mic: MicMonitor

    var body: some View {
        Page {
            Row("Camera") {
                DevicePicker(title: "Camera", automatic: "Automatic", devices: camera.cameras, missing: "A camera that isn't connected",
                             selection: Binding(get: { preferences.cameraID }, set: { camera.select($0) }))
                Toggle("Mirror the picture", isOn: Binding(get: { preferences.mirrored }, set: { _ in preferences.geometry = preferences.geometry.flipped }))
                Note(preferences.mirrored ? "You see yourself as in a mirror." : "You see yourself as others see you.")
                if camera.supportsCenterStage { Toggle("Center Stage", isOn: $preferences.centerStage) }
            }
            Row("Zoom") {
                HStack(spacing: 10) {
                    Slider(value: Binding(get: { preferences.zoom }, set: { preferences.geometry = preferences.geometry.zoomed(to: $0) }), in: 1...4) { Text("Zoom") }.labelsHidden().frame(width: 220)
                    Text("\(preferences.zoom, format: .number.precision(.fractionLength(1)))×").monospacedDigit().foregroundStyle(.secondary)
                }
                Note("Or pinch the mirror to zoom, and swipe with two fingers to move the picture.")
            }
            Row("Position") {
                let slack = preferences.geometry.slack(source: camera.sourceSize, in: preferences.mirrorSize)
                HStack(spacing: 8) {
                    Image(systemName: "arrow.left.and.right").foregroundStyle(.secondary).frame(width: 16)
                    Slider(value: $preferences.panX, in: -1...1) { Text("Left or right") }.labelsHidden().frame(width: 196)
                }.disabled(slack.width < 0.5)
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.and.down").foregroundStyle(.secondary).frame(width: 16)
                    Slider(value: $preferences.panY, in: -1...1) { Text("Up or down") }.labelsHidden().frame(width: 196)
                }.disabled(slack.height < 0.5)
                Button("Reset Zoom and Position") { preferences.geometry = FeedGeometry(mirrored: preferences.mirrored) }
                    .disabled(preferences.geometry == FeedGeometry(mirrored: preferences.mirrored))
            }
            Row("Filter", alignment: .top) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(58), spacing: 6), count: 6), alignment: .leading, spacing: 6) {
                    ForEach(PictureFilter.allCases) { filter in
                        IconButton(title: filter.title, isSelected: preferences.filter == filter) { preferences.filter = filter } picture: {
                            FilterPreview(filter: filter).frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                Note("Only for the mirror and your Snaps. People on a call see you without it.")
            }
            Rule()
            Row("Microphone") {
                Toggle("Show whether my microphone picks me up", isOn: $preferences.micCheck)
                Toggle("Only while I point at the mirror", isOn: $preferences.micOnHoverOnly).disabled(!preferences.micCheck).padding(.leading, 20)
                DevicePicker(title: "Microphone", automatic: "Same as macOS", devices: mic.microphones, missing: "A microphone that isn't connected",
                             selection: Binding(get: { preferences.microphoneID }, set: { mic.select($0) })).disabled(!preferences.micCheck)
                Note("The sound is measured, never recorded.")
            }
            Rule()
            Row("Effects") {
                Toggle("Show buttons for reactions", isOn: $preferences.reactionsEnabled)
                Note("Balloons, confetti, hearts and more. Reactions, Portrait and backgrounds are switched on in macOS's own Video menu, while the mirror is open.")
            }
        }
    }
}

private struct DevicePicker: View {
    let title: String
    let automatic: String
    let devices: [CaptureDevice]
    let missing: String
    @Binding var selection: String?

    var body: some View {
        Picker(title, selection: $selection) {
            Text(automatic).tag(String?.none)
            Divider()
            ForEach(devices) { Text($0.name).tag(String?.some($0.id)) }
            if let selection, !devices.contains(where: { $0.id == selection }) { Text(missing).tag(String?.some(selection)) }
        }
        .labelsHidden().frame(maxWidth: 280, alignment: .leading)
    }
}

// MARK: Snaps

private struct SnapsPane: View {
    @ObservedObject var preferences: Preferences

    var body: some View {
        Page {
            Row("Snaps") {
                Toggle("Take photos from the mirror", isOn: $preferences.snapsEnabled)
                Note("With the round button, or the space bar while the mirror is in front.")
            }
            Group {
                Row("Look", alignment: .top) {
                    HStack(spacing: 14) {
                        ForEach(SnapFrame.allCases) { frame in
                            FrameButton(frame: frame, date: preferences.snapDate, isSelected: preferences.snapFrame == frame) { preferences.snapFrame = frame }
                        }
                    }
                    Toggle("Write the date on it", isOn: $preferences.snapDate)
                    Toggle("Make writing readable", isOn: $preferences.snapReadable).disabled(!preferences.mirrored)
                    Note("Saves the photo as others see you, even while the mirror is flipped.")
                }
                Rule()
                Row("Timer") { Toggle("Count down from three", isOn: $preferences.snapCountdown) }
                Row("Afterwards") {
                    Picker("Afterwards", selection: $preferences.snapAutoSave) {
                        Text("Let me draw on it first").tag(false)
                        Text("Save it straight away").tag(true)
                    }.pickerStyle(.radioGroup).labelsHidden()
                }
                Row("Folder") {
                    HStack(spacing: 8) {
                        Text((preferences.snapFolderURL.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath)
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 230, alignment: .leading)
                        Button("Choose…", action: chooseFolder)
                    }
                    Note("To put a Snap in Photos, use the Share button.")
                }
            }.disabled(!preferences.snapsEnabled)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = preferences.snapFolderURL
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { preferences.snapFolder = url.path(percentEncoded: false) }
    }
}

private struct FrameButton: View {
    let frame: SnapFrame
    let date: Bool
    let isSelected: Bool
    let action: () -> Void

    private static let samples: [String: CGImage] = {
        var made: [String: CGImage] = [:]
        for frame in SnapFrame.allCases {
            for caption in ["", SnapStore.dateCaption()] {
                made[frame.rawValue + (caption.isEmpty ? "" : "+")] = SnapRenderer.render(photo: DemoPicture.image, frame: frame, caption: caption)
            }
        }
        return made
    }()

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(decorative: Self.samples[frame.rawValue + (date ? "+" : "")] ?? DemoPicture.image, scale: 1)
                    .resizable().interpolation(.high).scaledToFit().frame(width: 104, height: 72)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(.primary.opacity(0.06)))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: isSelected ? 2.5 : 0))
                Text(frame.title).font(.callout).foregroundStyle(isSelected ? .primary : .secondary)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: Icons

private struct IconsPane: View {
    @ObservedObject var preferences: Preferences

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("App icon").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 8) {
                ForEach(AppIcon.allCases) { icon in
                    IconButton(title: icon.title, isSelected: preferences.appIcon == icon) { preferences.appIcon = icon } picture: {
                        Image(nsImage: IconCache.image(icon)).resizable().frame(width: 76, height: 76)
                    }
                }
            }
            Note(preferences.showInDock ? "Used in the Dock while Glancer is running. Finder always shows the original."
                : "Used in Glancer's own windows, and in the Dock if you turn that on in General. Finder always shows the original.")
            Divider().padding(.vertical, 4)
            Text("Menu bar icon").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 8) {
                ForEach(MenuBarIcon.allCases) { icon in
                    IconButton(title: icon.title, isSelected: preferences.menuBarIcon == icon) { preferences.menuBarIcon = icon } picture: {
                        Image(nsImage: icon.image).renderingMode(.template).frame(height: 24)
                    }
                }
            }
        }
        .padding(24)
    }
}

private struct IconButton<Picture: View>: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let picture: Picture

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                picture
                Text(title).font(.caption).foregroundStyle(isSelected ? .primary : .secondary)
            }
            .padding(.vertical, 7).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10).fill(isSelected ? AnyShapeStyle(Color.accentColor.opacity(0.18)) : AnyShapeStyle(.clear)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: isSelected ? 1.5 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

@MainActor private enum IconCache {
    private static var images: [AppIcon: NSImage] = [:]
    static func image(_ icon: AppIcon) -> NSImage {
        if let image = images[icon] { return image }
        let image = icon.nsImage(size: 76)
        images[icon] = image
        return image
    }
}

// MARK: About

private struct AboutPane: View {
    @ObservedObject var preferences: Preferences
    let analytics: Analytics
    let looksOnline: Bool

    var body: some View {
        HStack(spacing: 16) {
            Image(nsImage: preferences.appIcon.nsImage(size: 80))
            VStack(alignment: .leading, spacing: 3) {
                Text("Glancer").font(.title.weight(.semibold))
                Text("Version \(Analytics.appVersion)").foregroundStyle(.secondary)
                Text("Free and open source, under the MIT license.").foregroundStyle(.secondary)
            }
        }
        .padding(.top, 20)
        Page {
            Row("Privacy") {
                Text("The camera runs only while the mirror is open, and the microphone only while its check is on. Pictures and sound never leave your Mac.")
                    .fixedSize(horizontal: false, vertical: true)
                if analytics.isAvailable { ShareUsageToggle(preferences: preferences, analytics: analytics) }
                else if looksOnline, preferences.looksForUpdates { Note("Glancer goes online only to ask GitHub for new versions, once a day.") }
                else if looksOnline { Note("Glancer goes online only when you look for a new version.") }
                else { Note("This copy of Glancer never connects to the internet.") }
            }
            Rule()
            Row("Keys") {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    ForEach([("Space", "Take a Snap"), ("H", "Hold to freeze the picture"), ("F", "Flip the picture"),
                             ("+  −  0", "Zoom in, out, reset"), ("Esc", "Close")], id: \.0) { key, action in
                        GridRow { Text(key).fontWeight(.medium); Text(action).foregroundStyle(.secondary) }
                    }
                }
                Note("While the mirror is in front.")
            }
        }
        Divider().padding(.horizontal, 24)
        ThankYou()
    }
}

/// A few words from the person who made Glancer, with their photo in the frame that Snaps get.
private struct ThankYou: View {
    /// Missing when Glancer runs without its bundle, as with `swift run`. Then there are only the words.
    private static let photo = Bundle.main.url(forResource: "thanks", withExtension: "jpg").flatMap(NSImage.init(contentsOf:))

    private func handwriting(_ size: CGFloat) -> Font { .custom("BradleyHandITCTT-Bold", size: size) }

    var body: some View {
        HStack(spacing: 28) {
            if let photo = Self.photo {
                VStack(spacing: 7) {
                    // The whole photo, in its own shape.
                    let scale = min(168 / photo.size.width, 186 / photo.size.height)
                    Image(nsImage: photo).resizable().frame(width: photo.size.width * scale, height: photo.size.height * scale)
                    Text("Thank you!").font(handwriting(21)).foregroundStyle(Color(white: 0.16)).padding(.bottom, 7)
                }
                .padding([.top, .horizontal], 9)
                .background(Color(red: 0.985, green: 0.98, blue: 0.965))
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .shadow(color: .black.opacity(0.28), radius: 7, y: 4)
                .rotationEffect(.degrees(-3))
                .accessibilityElement()
                .accessibilityLabel("Photo of Parixit, who made Glancer, with hands joined in thanks")
            }
            VStack(alignment: .leading, spacing: 9) {
                Text("Thank you for using Glancer").font(.title3.weight(.semibold))
                Text("I went looking for an app like this and found most of the good features locked behind a paywall. So I made one where nothing is locked.")
                Text("I believe software should be free: free to use, free to look inside, and free to make your own. If Glancer saves you from even one bad-hair video call, it was worth making.")
                Text("Parixit").font(handwriting(24)).padding(.top, 2)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 34).padding(.top, 20).padding(.bottom, 20)
    }
}

/// The question about anonymous counts, with exactly what they contain.
struct ShareUsageToggle: View {
    @ObservedObject var preferences: Preferences
    let analytics: Analytics
    @ViewState private var showsDetails = false

    var body: some View {
        Toggle("Share anonymous counts", isOn: Binding(get: { preferences.shareUsage == true }, set: { analytics.setSharing($0) }))
        VStack(alignment: .leading, spacing: 4) {
            Note("Shows how many people use Glancer, and which features.")
            Button("What's sent?") { showsDetails = true }.buttonStyle(.link).font(.callout)
                .popover(isPresented: $showsDetails, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Once a day, and when Glancer starts, this goes to Aptabase:").fontWeight(.medium)
                        Text(analytics.example).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                            .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.06)))
                        Text("Nothing in it identifies you. Aptabase sees your internet address when it arrives, as every website does, and uses it to work out your country and region and to avoid counting you twice in a day. Turning this off stops it at once.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16).frame(width: 380)
                }
        }
    }
}

// MARK: Pieces

/// Labels on the left, controls on the right, lined up down the whole page.
private struct Page<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 16) { content }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Row<Content: View>: View {
    let label: String
    let alignment: VerticalAlignment
    @ViewBuilder let content: Content

    /// Rows that start with pictures have no text to line the label up with, so they are centered.
    init(_ label: String, alignment: VerticalAlignment = .firstTextBaseline, @ViewBuilder content: () -> Content) {
        self.label = label
        self.alignment = alignment
        self.content = content()
    }

    var body: some View {
        GridRow(alignment: alignment) {
            Text(label + ":").frame(width: 138, alignment: .trailing).gridColumnAlignment(.trailing)
            VStack(alignment: .leading, spacing: 8) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct Rule: View {
    var body: some View { Divider().gridCellColumns(2) }
}

struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

private struct Warning: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
    }
}

extension RGBA {
    init?(_ color: Color) {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        self.init(c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
    }
}
