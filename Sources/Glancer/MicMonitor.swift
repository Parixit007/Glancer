import AVFoundation
import Combine
import CoreAudio
import GlancerCore

/// Listens to the microphone's volume. Samples are measured and dropped; no audio is stored.
final class MicMonitor: NSObject, ObservableObject {
    enum State: Equatable { case off, askingPermission, denied, noMicrophone, running, failed(String) }

    @Published private(set) var state = State.off
    @Published private(set) var reading = MicLevel()
    @Published private(set) var microphones: [CaptureDevice] = []
    @Published private(set) var activeMicrophoneID: String?

    private let preferences: Preferences
    private let isDemo: Bool
    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private let queue = DispatchQueue(label: "glancer.microphone")
    private let sampleQueue = DispatchQueue(label: "glancer.microphone.samples")
    private var wanted = false
    /// Whether the microphone has delivered anything since it was connected, silence included.
    private var hasSound = false
    private var demoTimer: Timer?

    init(preferences: Preferences, isDemo: Bool) {
        self.preferences = preferences
        self.isDemo = isDemo
        super.init()
        refreshMicrophones()
        output.setSampleBufferDelegate(self, queue: sampleQueue)
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.devicesChanged() }
        }
        guard !isDemo else { return }
        NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] note in
            guard let self, self.wanted else { return }
            self.state = .failed((note.userInfo?[AVCaptureSessionErrorKey] as? Error)?.localizedDescription ?? "The microphone stopped")
        }
        // Choosing another input in Control Center doesn't connect or disconnect anything.
        var input = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                               mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &input, .main) { [weak self] _, _ in self?.devicesChanged() }
    }

    private func devicesChanged() {
        refreshMicrophones()
        guard wanted, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
              preferredDevice()?.uniqueID != activeMicrophoneID else { return }
        connect()
    }

    func start() {
        guard !wanted else { return }
        wanted = true
        reading = MicLevel()
        if isDemo {
            state = .running
            demoTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                let now = ProcessInfo.processInfo.systemUptime
                self?.reading.update(decibels: -34 + 14 * sin(now * 17) * sin(now * 2.3), at: now)
            }
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            connect()
        case .notDetermined:
            state = .askingPermission
            AVCaptureDevice.requestAccess(for: .audio) { granted in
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
        guard wanted else { return }
        wanted = false
        state = .off
        demoTimer?.invalidate()
        demoTimer = nil
        guard !isDemo else { return }
        activeMicrophoneID = nil
        queue.async { [session] in
            if session.isRunning { session.stopRunning() }
            session.inputs.forEach(session.removeInput)
        }
    }

    func select(_ id: String?) {
        preferences.microphoneID = id
        if wanted, !isDemo, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { connect() }
    }

    private static func discover() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
    }

    private func refreshMicrophones() {
        microphones = isDemo ? [CaptureDevice(id: "demo", name: "Demo Microphone")]
            : Self.discover().map { CaptureDevice(id: $0.uniqueID, name: $0.localizedName) }
        if isDemo { activeMicrophoneID = "demo" }
    }

    private func preferredDevice() -> AVCaptureDevice? {
        let devices = Self.discover()
        if let chosen = devices.first(where: { $0.uniqueID == preferences.microphoneID }) { return chosen }
        return AVCaptureDevice.default(for: .audio) ?? devices.first
    }

    private func connect() {
        guard let device = preferredDevice() else {
            state = .noMicrophone
            activeMicrophoneID = nil
            return
        }
        activeMicrophoneID = device.uniqueID
        reading = MicLevel()
        state = .running
        hasSound = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, self.activeMicrophoneID == device.uniqueID, self.state == .running, !self.hasSound else { return }
            self.state = .failed("\(device.localizedName) isn't sending any sound")
        }
        queue.async { [self] in
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            var problem: String?
            do {
                let input = try AVCaptureDeviceInput(device: device)
                if session.canAddInput(input) { session.addInput(input) } else { problem = "\(device.localizedName) can't be used right now." }
            } catch {
                problem = error.localizedDescription
            }
            if !session.outputs.contains(output), session.canAddOutput(output) { session.addOutput(output) }
            session.commitConfiguration()
            if problem == nil, !session.isRunning { session.startRunning() }
            if let problem {
                DispatchQueue.main.async { if self.activeMicrophoneID == device.uniqueID { self.state = .failed(problem) } }
            }
        }
    }
}

extension MicMonitor: AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_: AVCaptureOutput, didOutput _: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let loudest = connection.audioChannels.map(\.averagePowerLevel).max() else { return }
        let now = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async {
            guard self.wanted else { return }
            self.hasSound = true
            self.reading.update(decibels: Double(loudest), at: now)
        }
    }
}
