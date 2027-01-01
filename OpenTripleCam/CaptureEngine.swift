// CaptureEngine.swift
// Runs up to three cameras at once and connects each one to its preview and its stream.
//
// USAGE
//   let engine = CaptureEngine()          nil when the device cannot run several cameras
//   engine.onReport = { report in }       called on the main queue after every change
//   engine.apply(settings)                builds everything new, also after a USB camera was plugged in
//   engine.pause() / engine.resume()      background and foreground
//
// UVC camera: only where the system offers USB cameras, which today means iPads with USB-C.
// On an iPhone the system lists none, so that window stays empty.

import AVFoundation
import UIKit

struct CameraReport: Equatable {
    var camera: String?          // nil: no picture in this window
    var detail = ""
    var mirrored = false
}

struct EngineReport: Equatable {
    var cameras = [CameraReport](repeating: CameraReport(), count: Slot.allCases.count)
    var note: String?            // reduced quality and similar
    var interruption: String?
}

final class CaptureEngine {
    let channels = Slot.allCases.map { StreamChannel(slot: $0) }
    let layers: [AVCaptureVideoPreviewLayer]
    var onReport: ((EngineReport) -> Void)?

    private final class Camera {
        let device: AVCaptureDevice
        let picture: AVCaptureConnection
        let preview: AVCaptureConnection?
        init(device: AVCaptureDevice, picture: AVCaptureConnection, preview: AVCaptureConnection?) {
            self.device = device
            self.picture = picture
            self.preview = preview
        }
    }

    private let session: AVCaptureMultiCamSession
    private let queue = DispatchQueue(label: "triplecam.session")
    private var cameras: [Slot: Camera] = [:]          // on the queue
    private var report = EngineReport()                // on the queue
    private var settings = AppSettings()                  // on the queue
    private var wanted = false                         // on the queue: should the cameras run?

    private var coordinators: [AVCaptureDevice.RotationCoordinator] = []    // on the main queue
    private var angles: [NSKeyValueObservation] = []                        // on the main queue
    private var usbWatch: NSKeyValueObservation?
    private var observers: [NSObjectProtocol] = []
    private let usb = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified)

    init?() {
        guard AVCaptureMultiCamSession.isMultiCamSupported else { return nil }
        let session = AVCaptureMultiCamSession()
        self.session = session
        layers = Slot.allCases.map { _ in
            let layer = AVCaptureVideoPreviewLayer(sessionWithNoConnection: session)
            layer.videoGravity = .resizeAspectFill
            return layer
        }
        watch()
    }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    // MARK: Control

    func apply(_ new: AppSettings) {
        queue.async { [self] in
            settings = new
            wanted = true
            build()
        }
    }

    func pause() {
        queue.async { [self] in
            wanted = false
            if session.isRunning { session.stopRunning() }
        }
    }

    func resume() {
        queue.async { [self] in
            wanted = true
            run()
        }
    }

    private func run() {
        guard wanted, !cameras.isEmpty, !session.isRunning else { return }
        session.startRunning()
    }

    private func publish() {
        let copy = report
        DispatchQueue.main.async { self.onReport?(copy) }
    }

    // MARK: Events

    private func watch() {
        usbWatch = usb.observe(\.devices, options: [.new]) { [weak self] _, _ in
            guard let self else { return }
            self.queue.async { if self.wanted { self.build() } }
        }
        func on(_ name: String, _ action: @escaping (CaptureEngine, Notification) -> Void) {
            observers.append(NotificationCenter.default.addObserver(
                forName: NSNotification.Name(name), object: session, queue: nil) { [weak self] note in
                    guard let self else { return }
                    self.queue.async { action(self, note) }
                })
        }
        on(tc_name_interrupted()) { me, note in
            let raw = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int ?? 0
            me.report.interruption = CaptureEngine.reason(raw)
            me.publish()
        }
        on(tc_name_interruption_ended()) { me, _ in
            me.report.interruption = nil
            me.publish()
            me.run()
        }
        on(tc_name_runtime_error()) { me, note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
            me.report.interruption = "Camera error \(error?.code ?? 0), restarting"
            me.publish()
            me.queue.asyncAfter(deadline: .now() + 1) {
                me.report.interruption = nil
                me.run()
                me.publish()
            }
        }
    }

    private static func reason(_ raw: Int) -> String {
        switch AVCaptureSession.InterruptionReason(rawValue: raw) {
        case .videoDeviceInUseByAnotherClient: return "Another app is using the camera"
        case .videoDeviceNotAvailableDueToSystemPressure: return "Cameras stopped, the device is too hot"
        case .videoDeviceNotAvailableInBackground: return "Cameras are off in the background"
        default: return "Cameras interrupted by the system"
        }
    }

    // MARK: Building

    /// Tries the wanted size first. When three cameras are too much for the device, tries 720p, then two cameras.
    private func build() {
        if session.isRunning { session.stopRunning() }
        report = EngineReport()
        var steps = [(height: settings.height, slots: Slot.allCases)]
        if settings.height > 720 { steps.append((720, Slot.allCases)) }
        steps.append((settings.height, [.rear, .front]))
        steps.append((720, [.rear, .front]))
        steps.append((720, [.rear]))

        for (number, step) in steps.enumerated() {
            assemble(height: step.height, slots: step.slots)
            // Above 1 the session refuses to start.
            if session.hardwareCost <= 1 {
                if number > 0 {
                    report.note = step.slots.count == Slot.allCases.count
                        ? "Reduced to \(step.height)p: all cameras at \(settings.height)p are too much for this device"
                        : "This device cannot run all cameras at once"
                }
                break
            }
        }
        run()
        publish()
        followRotation()
    }

    private func assemble(height: Int, slots: [Slot]) {
        session.beginConfiguration()
        session.connections.forEach { session.removeConnection($0) }
        session.outputs.forEach { session.removeOutput($0) }
        session.inputs.forEach { session.removeInput($0) }
        cameras = [:]
        for slot in Slot.allCases {
            report.cameras[slot.rawValue] = CameraReport(detail: slots.contains(slot) ? "" : device(for: slot) == nil ? missing(slot) : "Too much for this device")
            if slots.contains(slot) { add(slot, height: height) }
        }
        session.commitConfiguration()
    }

    private func add(_ slot: Slot, height: Int) {
        func fail(_ text: String) { report.cameras[slot.rawValue] = CameraReport(detail: text) }

        guard let device = device(for: slot) else { return fail(missing(slot)) }
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            return fail("\(device.localizedName) cannot run together with the other cameras")
        }
        session.addInputWithNoConnections(input)
        guard let port = input.ports(for: .video, sourceDeviceType: device.deviceType, sourceDevicePosition: device.position).first
                ?? input.ports.first(where: { $0.mediaType == .video }) else {
            session.removeInput(input)
            return fail("\(device.localizedName) delivers no picture")
        }
        guard let size = configure(device, input: input, height: height) else {
            session.removeInput(input)
            return fail("\(device.localizedName) has no suitable landscape format")
        }

        let channel = channels[slot.rawValue]
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(channel, queue: channel.queue)
        guard session.canAddOutput(output) else {
            session.removeInput(input)
            return fail("\(device.localizedName) cannot be added")
        }
        session.addOutputWithNoConnections(output)
        let picture = AVCaptureConnection(inputPorts: [port], output: output)
        guard session.canAddConnection(picture) else {
            session.removeOutput(output)
            session.removeInput(input)
            return fail("\(device.localizedName) cannot be connected")
        }
        session.addConnection(picture)

        // The front preview works like a mirror, the transmitted picture does not.
        let mirrored = device.position == .front
        if picture.isVideoMirroringSupported {
            picture.automaticallyAdjustsVideoMirroring = false
            picture.isVideoMirrored = false
        }
        // Filling the 16:9 window shows exactly the part that is sent when the phone is held upright.
        // A USB camera is sent as it is, so its whole picture stays visible.
        let layer = layers[slot.rawValue]
        let gravity: AVLayerVideoGravity = device.deviceType == .external ? .resizeAspect : .resizeAspectFill
        DispatchQueue.main.async { layer.videoGravity = gravity }
        let preview = AVCaptureConnection(inputPort: port, videoPreviewLayer: layer)
        let hasPreview = session.canAddConnection(preview)
        if hasPreview {
            session.addConnection(preview)
            if preview.isVideoMirroringSupported {
                preview.automaticallyAdjustsVideoMirroring = false
                preview.isVideoMirrored = mirrored
            }
        }
        channel.setQuality(StreamQuality(hevc: settings.hevc, megabit: settings.megabit, fps: settings.fps))
        cameras[slot] = Camera(device: device, picture: picture, preview: hasPreview ? preview : nil)
        report.cameras[slot.rawValue] = CameraReport(camera: device.localizedName, detail: size, mirrored: mirrored)
    }

    private func builtIn(_ types: [AVCaptureDevice.DeviceType], _ position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        types.lazy.compactMap { AVCaptureDevice.default($0, for: .video, position: position) }.first
    }

    private func device(for slot: Slot) -> AVCaptureDevice? {
        switch slot {
        case .rear: return builtIn([.builtInWideAngleCamera], .back)
        case .front: return builtIn([.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTrueDepthCamera], .front)
        case .uvc: return usb.devices.first
        }
    }

    private func missing(_ slot: Slot) -> String {
        guard slot == .uvc else { return "No camera" }
        // The iPhone offers no USB cameras, so its window stays empty.
        return UIDevice.current.userInterfaceIdiom == .pad ? "Connect a USB camera" : ""
    }

    /// Returns a text such as "1920 x 1080, 30 fps", nil when nothing fits.
    private func configure(_ device: AVCaptureDevice, input: AVCaptureDeviceInput, height: Int) -> String? {
        let multi = device.formats.filter(\.isMultiCamSupported)
        let formats = multi.isEmpty && device.deviceType == .external ? device.formats : multi
        let choices = formats.map { f -> FormatChoice in
            let size = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            let type = CMFormatDescriptionGetMediaSubType(f.formatDescription)
            return FormatChoice(
                width: Int(size.width), height: Int(size.height),
                rates: f.videoSupportedFrameRateRanges.map { $0.minFrameRate...$0.maxFrameRate },
                binned: f.isVideoBinned,
                plain420: type == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || type == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
        }
        guard let index = FormatChoice.best(of: choices, height: height, fps: settings.fps) else { return nil }
        let format = formats[index], choice = choices[index]
        guard (try? device.lockForConfiguration()) != nil else { return nil }
        defer { device.unlockForConfiguration() }
        device.activeFormat = format

        // A duration outside the supported ranges would crash the app, so take it from the range itself at the limits.
        let fps = Double(settings.fps)
        let ranges = format.videoSupportedFrameRateRanges
        func distance(_ r: AVFrameRateRange) -> Double { max(r.minFrameRate - fps, fps - r.maxFrameRate, 0) }
        guard let range = ranges.min(by: { distance($0) < distance($1) }) else { return nil }
        let duration: CMTime
        if fps >= range.maxFrameRate - 0.05 {
            duration = range.minFrameDuration
        } else if fps <= range.minFrameRate + 0.05 {
            duration = range.maxFrameDuration
        } else {
            duration = CMTime(value: 1, timescale: CMTimeScale(settings.fps))
        }
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        // Tells the system that the faster rates of this format are not needed, which lowers the load.
        if device.deviceType != .external { input.videoMinFrameDurationOverride = duration }

        let real = Int((1 / CMTimeGetSeconds(duration)).rounded())
        return "\(choice.width) x \(choice.height), \(real) fps"
    }

    // MARK: Rotation

    /// Keeps the picture upright in every position. StreamChannel turns a portrait picture into a landscape one.
    private func followRotation() {
        let current = Slot.allCases.compactMap { slot in cameras[slot].map { (slot, $0) } }
        DispatchQueue.main.async { [self] in
            angles = []
            coordinators = []
            for (slot, camera) in current where camera.device.deviceType != .external {
                let c = AVCaptureDevice.RotationCoordinator(device: camera.device, previewLayer: layers[slot.rawValue])
                coordinators.append(c)
                angles.append(c.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.initial, .new]) { [weak self] c, _ in
                    self?.turn(camera.picture, to: c.videoRotationAngleForHorizonLevelCapture)
                })
                if let preview = camera.preview {
                    angles.append(c.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] c, _ in
                        self?.turn(preview, to: c.videoRotationAngleForHorizonLevelPreview)
                    })
                }
            }
        }
    }

    private func turn(_ connection: AVCaptureConnection, to angle: CGFloat) {
        guard let level = Upright.angle(Double(angle)) else { return }
        queue.async {
            if connection.isVideoRotationAngleSupported(CGFloat(level)) { connection.videoRotationAngle = CGFloat(level) }
        }
    }
}

enum Upright {
    /// Rounds to 0, 90, 180 or 270 degrees. nil for anything in between: keep what was there before.
    static func angle(_ angle: Double) -> Double? {
        let turned = ((angle.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)
        let quarter = (turned / 90).rounded() * 90
        guard abs(turned - quarter) < 1 else { return nil }
        return quarter == 360 ? 0 : quarter
    }
}
