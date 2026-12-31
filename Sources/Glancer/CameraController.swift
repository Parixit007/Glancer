import AVFoundation
import Combine
import CoreImage
import GlancerCore
import os
import QuartzCore

struct CaptureDevice: Identifiable, Hashable {
    let id: String
    let name: String
}

/// Owns the camera. It runs only while a mirror is on screen; nothing is recorded or kept.
final class CameraController: NSObject, ObservableObject {
    enum State: Equatable {
        case off, askingPermission, denied, noCamera, starting, running, failed(String)
    }

    @Published private(set) var state = State.off
    @Published private(set) var cameras: [CaptureDevice] = []
    @Published private(set) var activeCameraID: String?
    @Published private(set) var sourceSize = CGSize(width: 1920, height: 1080)
    @Published private(set) var supportsCenterStage = false
    @Published private(set) var reactions: [AVCaptureReactionType] = []
    @Published private(set) var canReact = false
    /// The frame that is held still, shown on top of the live picture.
    @Published private(set) var still: CGImage?
    /// Whether `filteredLayer` has the current picture.
    @Published private(set) var showsFiltered = false

    /// The layer that shows the picture. Only one mirror is ever open, so one layer is enough.
    let pictureLayer: CALayer

    /// The picture with a filter, to put on top of `pictureLayer`.
    var filteredLayer: CALayer { screen.layer }

    /// Shows a drawing instead of the camera.
    let isDemo: Bool
    /// Makes the drawing move and arrive frame by frame, like a camera's picture.
    var demoMoves = DeveloperOptions.demoMoves

    private let preferences: Preferences
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "glancer.camera")
    private let frameQueue = DispatchQueue(label: "glancer.camera.frames")
    private let imageContext = CIContext()
    private let screen = FilterScreen()
    private var demoCamera: DemoCamera?

    /// Shared with the frame queue.
    private struct Pending {
        /// False while cameras are being swapped, when frames can still be the old camera's.
        var isReady = false
        var size: CGSize?
        var requests: [(CGImage?) -> Void] = []
        var filter = PictureFilter.none
    }
    private let pending = OSAllocatedUnfairLock(uncheckedState: Pending())

    private var wanted = false
    private var wantsStill = false
    /// Used on the frame queue only.
    private var wasFiltered = false
    private var appliedCenterStage = false
    private var device: AVCaptureDevice?
    private var deviceObservers: [NSKeyValueObservation] = []
    private var suspension: NSKeyValueObservation?

    init(preferences: Preferences, isDemo: Bool) {
        self.preferences = preferences
        self.isDemo = isDemo
        if isDemo {
            let layer = CALayer()
            layer.contents = DemoPicture.image
            layer.contentsGravity = .resize
            pictureLayer = layer
        } else {
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            pictureLayer = layer
        }
        super.init()
        refreshCameras()
        guard !isDemo else { return }

        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: frameQueue)
        let center = NotificationCenter.default
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.devicesChanged() }
        }
        center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
            self?.fail(error?.localizedDescription ?? "The camera stopped unexpectedly.")
        }
        center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] _ in
            self?.fail("macOS has paused the camera.")
        }
        center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: .main) { [weak self] _ in
            if self?.wanted == true { self?.connect() }
        }
        // Both can change in macOS while Glancer runs: which camera it prefers, and Center Stage in Control Center.
        // Reading the preferred camera early matters too, because the first answer is always nil.
        for property in Self.watchedProperties {
            AVCaptureDevice.self.addObserver(self, forKeyPath: property, options: [.new], context: nil)
        }
    }

    private static let watchedProperties = ["systemPreferredCamera", "centerStageEnabled"]

    override func observeValue(forKeyPath property: String?, of _: Any?, change _: [NSKeyValueChangeKey: Any]?, context _: UnsafeMutableRawPointer?) {
        DispatchQueue.main.async { [self] in
            if property == "systemPreferredCamera" { devicesChanged() } else { followCenterStage() }
        }
    }

    deinit {
        guard !isDemo else { return }
        for property in Self.watchedProperties { AVCaptureDevice.self.removeObserver(self, forKeyPath: property) }
    }

    /// Shows what went wrong, with a button to try again.
    private func fail(_ reason: String) {
        guard wanted else { return }
        thaw()
        state = .failed(reason)
        dropRequests()
    }

    /// Tells anyone waiting for a frame that none is coming.
    private func dropRequests() {
        let waiting = pending.withLockUnchecked { value in
            let requests = value.requests, filter = value.filter
            value = Pending()
            value.filter = filter
            return requests
        }
        waiting.forEach { $0(nil) }
    }

    // MARK: Turning on and off

    func start() {
        wanted = true
        applyFilter()
        if isDemo {
            sourceSize = CGSize(width: DemoPicture.image.width, height: DemoPicture.image.height)
            reactions = [.thumbsUp, .thumbsDown, .balloons, .heart, .fireworks, .rain, .confetti, .lasers]
            canReact = true
            if demoMoves {
                state = .starting
                pending.withLockUnchecked { $0.isReady = true }
                demoCamera = DemoCamera(queue: frameQueue, preview: pictureLayer) { [weak self] in self?.received($0) }
            } else {
                state = DeveloperOptions.demoState
            }
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            connect()
        case .notDetermined:
            state = .askingPermission
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    guard self.wanted else { return }
                    granted ? self.connect() : (self.state = .denied)
                }
            }
        default:
            state = .denied
        }
    }

    func stop() {
        wanted = false
        thaw()
        state = .off
        deviceObservers = []
        suspension = nil
        canReact = false
        showsFiltered = false
        demoCamera = nil
        dropRequests()
        guard !isDemo else { return }
        activeCameraID = nil
        device = nil
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
            // Dropping the input as well guarantees the camera light goes out.
            session.inputs.forEach(session.removeInput)
        }
    }

    func select(_ id: String?) {
        preferences.cameraID = id
        if wanted, !isDemo, AVCaptureDevice.authorizationStatus(for: .video) == .authorized { connect() }
    }

    private func connect() {
        refreshCameras()
        thaw() // another camera, or the same one starting again
        dropRequests()
        guard let device = preferredDevice() else {
            state = .noCamera
            activeCameraID = nil
            self.device = nil
            return
        }
        self.device = device
        activeCameraID = device.uniqueID
        state = .starting
        expectPicture(from: device)

        sessionQueue.async { [self] in
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            var problem: String?
            do {
                let input = try AVCaptureDeviceInput(device: device)
                if session.canAddInput(input) {
                    session.addInput(input)
                } else {
                    problem = "\(device.localizedName) can't be used right now."
                }
            } catch {
                problem = error.localizedDescription
            }
            if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
            if !session.outputs.contains(output), session.canAddOutput(output) { session.addOutput(output) }
            // Flipping is done by FeedGeometry, so the raw picture must stay unflipped.
            for connection in [(pictureLayer as? AVCaptureVideoPreviewLayer)?.connection, output.connection(with: .video)] {
                guard let connection, connection.isVideoMirroringSupported else { continue }
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
            session.commitConfiguration()
            pending.withLockUnchecked { $0.isReady = true }
            if problem == nil, !session.isRunning { session.startRunning() }

            DispatchQueue.main.async { [self] in
                guard wanted, self.device === device else { return }
                if let problem {
                    fail(problem)
                } else {
                    watchEffects(of: device)
                }
            }
        }
    }

    /// Says so if no picture arrives, instead of waiting for ever.
    private func expectPicture(from device: AVCaptureDevice) {
        let covered = "Its lid or shutter is closed."
        suspension = device.observe(\.isSuspended) { [weak self] device, _ in
            let isSuspended = device.isSuspended
            DispatchQueue.main.async {
                guard let self, self.wanted, self.device === device else { return }
                isSuspended ? self.fail(covered) : self.connect()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.device === device, self.state == .starting else { return }
            self.fail(device.isSuspended ? covered : "\(device.localizedName) isn't sending a picture.")
        }
    }

    // MARK: Devices

    private static func discover() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera],
            mediaType: .video, position: .unspecified
        ).devices
    }

    private func refreshCameras() {
        cameras = isDemo ? [CaptureDevice(id: "demo", name: "Demo Camera")]
            : Self.discover().map { CaptureDevice(id: $0.uniqueID, name: $0.localizedName) }
        if isDemo { activeCameraID = "demo" }
    }

    private func preferredDevice() -> AVCaptureDevice? {
        let devices = Self.discover()
        if let chosen = devices.first(where: { $0.uniqueID == preferences.cameraID }) { return chosen }
        if let system = AVCaptureDevice.systemPreferredCamera, devices.contains(system) { return system }
        return devices.first
    }

    private func devicesChanged() {
        refreshCameras()
        guard wanted, AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        // Reconnect only if the best camera is now a different one, or the current one failed.
        if preferredDevice()?.uniqueID != device?.uniqueID { return connect() }
        if case .failed = state { connect() }
    }

    // MARK: Effects

    private func watchEffects(of device: AVCaptureDevice) {
        supportsCenterStage = device.formats.contains { $0.isCenterStageSupported }
        applyCenterStage()
        reactions = device.availableReactionTypes.sorted { $0.rawValue < $1.rawValue }
        deviceObservers = [
            device.observe(\.canPerformReactionEffects, options: [.initial, .new]) { [weak self] device, _ in
                let value = device.canPerformReactionEffects
                DispatchQueue.main.async { self?.canReact = value }
            },
        ]
    }

    func applyCenterStage() {
        guard !isDemo, supportsCenterStage else { return }
        // Control Center can change this too, so only act when Glancer's own switch was moved.
        guard preferences.centerStage != appliedCenterStage else { return }
        appliedCenterStage = preferences.centerStage
        AVCaptureDevice.centerStageControlMode = .cooperative
        AVCaptureDevice.isCenterStageEnabled = preferences.centerStage
    }

    /// Keeps Glancer's switch in step with the one in Control Center.
    private func followCenterStage() {
        let isOn = AVCaptureDevice.isCenterStageEnabled
        guard wanted, supportsCenterStage, isOn != preferences.centerStage else { return }
        appliedCenterStage = isOn
        preferences.centerStage = isOn
    }

    func react(with type: AVCaptureReactionType) {
        guard let device, device.canPerformReactionEffects, device.availableReactionTypes.contains(type) else { return }
        device.performEffect(for: type)
    }

    func showSystemVideoEffects() {
        AVCaptureDevice.showSystemUserInterface(.videoEffects)
    }

    // MARK: Filters

    /// Also called while the mirror is open, whenever a setting has changed.
    func applyFilter() {
        let filter = preferences.filter
        let old = pending.withLockUnchecked { value in
            defer { value.filter = filter }
            return value.filter
        }
        if isDemo, !demoMoves { pictureLayer.contents = DemoPicture.filtered(filter) }
        guard filter != old else { return }
        thaw() // the frozen picture has the old filter in it
        if filter == .none, showsFiltered { showsFiltered = false }
    }

    // MARK: Stills

    /// Holds the picture still until `thaw()`.
    func freeze() {
        guard state == .running, !wantsStill else { return }
        wantsStill = true
        nextFrame { [weak self] frame in
            if let self, self.wantsStill, self.still == nil { self.still = frame }
        }
    }

    func thaw() {
        wantsStill = false
        if still != nil { still = nil }
    }

    /// Hands back the next frame, unflipped and uncropped, or nil if the camera stops first. While the picture is held still, it is that one.
    func nextFrame(_ completion: @escaping (CGImage?) -> Void) {
        if let still { return completion(still) }
        if isDemo, !demoMoves { return completion(DemoPicture.filtered(preferences.filter)) }
        guard state == .running else { return completion(nil) }
        pending.withLockUnchecked { $0.requests.append(completion) }
    }
}

extension CameraController: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from _: AVCaptureConnection) {
        if let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) { received(buffer) }
    }

    /// Every frame comes through here, on the frame queue.
    private func received(_ buffer: CVPixelBuffer) {
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        let (isNewSize, requests, filter) = pending.withLockUnchecked { value -> (Bool, [(CGImage?) -> Void], PictureFilter) in
            guard value.isReady else { return (false, [], .none) }
            let result = (value.size != size, value.requests, value.filter)
            value.size = size
            value.requests = []
            return result
        }
        let picture = filter.apply(to: CIImage(cvPixelBuffer: buffer))
        let isFiltered = filter != .none && screen.draw(picture)
        if isNewSize || isFiltered != wasFiltered {
            wasFiltered = isFiltered
            DispatchQueue.main.async { [self] in
                guard wanted, pending.withLockUnchecked({ $0.isReady }) else { return }
                // Together, so that the plain picture is never seen for a moment first.
                showsFiltered = isFiltered && preferences.filter != .none
                sourceSize = size
                state = .running
            }
        }
        if !requests.isEmpty {
            let image = imageContext.createCGImage(picture, from: picture.extent)
            DispatchQueue.main.async { requests.forEach { $0(image) } }
        }
    }
}
