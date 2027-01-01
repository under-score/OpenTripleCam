// StreamChannel.swift
// One camera stream: takes the pictures of one camera, compresses them and hands them to NDI.
//
// USAGE
//   channel.start(name:vendor:)    makes the stream visible in the network
//   channel.stop()                 removes it
//   channel.quality = ...          codec, data rate and picture rate, may change while transmitting
//   channel.snapshot { status in } figures since the last call, on the main queue
//
// The stream is always landscape. When the phone is held upright, the middle of the picture is cut out
// in 16:9 and enlarged to the same size, so receivers see no change of format.
//
// Everything runs on the serial queue of the channel. Pictures are only compressed while
// at least one device receives the stream, which keeps the phone cooler.

import AVFoundation
import CoreMedia
import CoreVideo
import VideoToolbox

struct StreamQuality: Equatable {
    var hevc = false
    var megabit = 10
    var fps = 30
}

struct StreamStatus: Equatable {
    var on = false
    var receivers = 0
    var pictures = 0
    var megabit = 0.0
    var width = 0
    var height = 0
    var problem: String?
}

/// One hardware encoder. NDI HX needs two of them for each camera: full size and a small preview.
final class PictureEncoder {
    let width: Int
    let height: Int
    private let session: VTCompressionSession

    init?(width: Int, height: Int, quality: StreamQuality, bitsPerSecond: Int) {
        var made: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(width), height: Int32(height),
            codecType: quality.hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264,
            encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
            outputCallback: nil, refcon: nil, compressionSessionOut: &made)
        guard status == noErr, let made else { return nil }
        self.width = width
        self.height = height
        session = made
        set(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
        set(kVTCompressionPropertyKey_ProfileLevel,
            quality.hevc ? kVTProfileLevel_HEVC_Main_AutoLevel : kVTProfileLevel_H264_High_AutoLevel)
        set(kVTCompressionPropertyKey_AverageBitRate, bitsPerSecond as CFNumber)
        // At most 1.5 times the average within one second.
        set(kVTCompressionPropertyKey_DataRateLimits, [bitsPerSecond / 8 * 3 / 2, 1] as CFArray)
        set(kVTCompressionPropertyKey_ExpectedFrameRate, quality.fps as CFNumber)
        set(kVTCompressionPropertyKey_MaxKeyFrameInterval, quality.fps as CFNumber)
        VTCompressionSessionPrepareToEncodeFrames(made)
    }

    deinit { VTCompressionSessionInvalidate(session) }

    private func set(_ key: CFString, _ value: CFTypeRef?) {
        VTSessionSetProperty(session, key: key, value: value)
    }

    func encode(_ picture: CVPixelBuffer, at time: CMTime, key: Bool, done: @escaping (CMSampleBuffer?) -> Void) {
        let options = key ? [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue!] as CFDictionary : nil
        let status = VTCompressionSessionEncodeFrame(
            session, imageBuffer: picture, presentationTimeStamp: time, duration: .invalid,
            frameProperties: options, infoFlagsOut: nil) { status, _, sample in
                done(status == noErr ? sample : nil)
            }
        if status != noErr { done(nil) }
    }
}

final class StreamChannel: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let slot: Slot
    let queue: DispatchQueue
    private let hx = tc_is_hx()

    // Only used on the queue
    private var sender: OpaquePointer?
    private var quality = StreamQuality()
    private var full: PictureEncoder?
    private var small: PictureEncoder?
    private var smallPool: CVPixelBufferPool?
    private var scaler: VTPixelTransferSession?
    private var cropper: VTPixelTransferSession?
    private var cropPool: CVPixelBufferPool?
    private var cropSize = (width: 0, height: 0)
    private var wasIdle = true
    private var lastKey: [Bool: Double] = [:]     // preview or not: time of the last forced key frame
    private var waiting = 0
    private var status = StreamStatus()
    private var bytes = 0
    private var pictures = 0
    private var since = DispatchTime.now()

    init(slot: Slot) {
        self.slot = slot
        queue = DispatchQueue(label: "triplecam.channel.\(slot.rawValue)", qos: .userInteractive)
        super.init()
    }

    func start(name: String, vendor: String?) {
        queue.async { [self] in
            removeSender()
            sender = tc_sender_create(name, vendor)
            wasIdle = true
            status.on = sender != nil
            status.problem = sender == nil ? "NDI could not create the stream" : nil
        }
    }

    func stop() { queue.async { [self] in removeSender(); status.problem = nil } }

    /// Used when the app goes to the background: returns after the stream has left the network.
    func stopAndWait() { queue.sync { removeSender() } }

    func setQuality(_ new: StreamQuality) {
        queue.async { [self] in
            guard new != quality else { return }
            quality = new
            dropEncoders()
        }
    }

    func snapshot(_ done: @escaping (StreamStatus) -> Void) {
        queue.async { [self] in
            let now = DispatchTime.now()
            let seconds = max(Double(now.uptimeNanoseconds - since.uptimeNanoseconds) / 1e9, 0.001)
            var s = status
            s.receivers = sender.map { Int(tc_sender_receivers($0)) } ?? 0
            s.pictures = Int((Double(pictures) / seconds).rounded())
            s.megabit = hx ? Double(bytes) * 8 / 1e6 / seconds : 0
            since = now
            bytes = 0
            pictures = 0
            DispatchQueue.main.async { done(s) }
        }
    }

    private func removeSender() {
        if let sender { tc_sender_destroy(sender) }
        sender = nil
        status.on = false
        dropEncoders()
    }

    private func dropEncoders() {
        full = nil
        small = nil
        smallPool = nil
        lastKey = [:]
    }

    // MARK: Pictures

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let sender, let camera = CMSampleBufferGetImageBuffer(sample) else { return }
        guard tc_sender_receivers(sender) > 0 else { wasIdle = true; return }
        guard let picture = landscape(camera) else { status.problem = "The picture could not be cropped"; return }
        status.width = CVPixelBufferGetWidth(picture)
        status.height = CVPixelBufferGetHeight(picture)

        if hx {
            compress(picture, at: CMSampleBufferGetPresentationTimeStamp(sample), sender: sender)
        } else {
            count(Int(tc_sender_send_pixels(sender, picture, Int32(quality.fps))), preview: false)
        }
        wasIdle = false
    }

    /// Size of the transmitted picture: a portrait picture gives the same format lying on its side.
    static func landscapeSize(width: Int, height: Int) -> (width: Int, height: Int) {
        width >= height ? (width, height) : (height, width)
    }

    private func landscape(_ picture: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(picture), height = CVPixelBufferGetHeight(picture)
        if width >= height { return picture }
        let size = StreamChannel.landscapeSize(width: width, height: height)
        if cropPool == nil || cropSize != size {
            cropPool = StreamChannel.pool(width: size.width, height: size.height)
            cropSize = size
        }
        if cropper == nil {
            VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &cropper)
            // Trim fills the target and cuts off what does not fit, without distortion.
            if let cropper { VTSessionSetProperty(cropper, key: kVTPixelTransferPropertyKey_ScalingMode, value: kVTScalingMode_Trim) }
        }
        guard let cropPool, let cropper else { return nil }
        var result: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, cropPool, &result)
        guard let result, VTPixelTransferSessionTransferImage(cropper, from: picture, to: result) == noErr else { return nil }
        CVBufferPropagateAttachments(picture, result)        // color description
        return result
    }

    private static func pool(width: Int, height: Int) -> CVPixelBufferPool? {
        var made: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]
        ] as [CFString: Any] as CFDictionary, &made)
        return made
    }

    private func compress(_ picture: CVPixelBuffer, at time: CMTime, sender: OpaquePointer) {
        let width = CVPixelBufferGetWidth(picture), height = CVPixelBufferGetHeight(picture)
        if full?.width != width || full?.height != height {
            dropEncoders()
            full = PictureEncoder(width: width, height: height, quality: quality, bitsPerSecond: quality.megabit * 1_000_000)
            let h = StreamChannel.previewHeight(width: width, height: height)
            small = PictureEncoder(width: 640, height: h, quality: quality, bitsPerSecond: 1_000_000)
            smallPool = StreamChannel.pool(width: 640, height: h)
            if scaler == nil { VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &scaler) }
        }
        guard let full else { status.problem = "The video encoder is not available"; return }
        guard waiting < 6 else { return }                    // the encoder is behind, skip this picture

        send(picture, at: time, with: full, preview: false, sender: sender)
        if let small, let tiny = shrink(picture) { send(tiny, at: time, with: small, preview: true, sender: sender) }
    }

    /// 640 pixels wide in the proportion of the camera, even number of lines.
    static func previewHeight(width: Int, height: Int) -> Int { max(2, Int((640.0 * Double(height) / Double(width) / 2).rounded()) * 2) }

    private func shrink(_ picture: CVPixelBuffer) -> CVPixelBuffer? {
        guard let smallPool, let scaler else { return nil }
        var tiny: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, smallPool, &tiny)
        guard let tiny, VTPixelTransferSessionTransferImage(scaler, from: picture, to: tiny) == noErr else { return nil }
        return tiny
    }

    private func send(_ picture: CVPixelBuffer, at time: CMTime, with encoder: PictureEncoder, preview: Bool, sender: OpaquePointer) {
        let hevc = quality.hevc, fps = Int32(quality.fps)
        // The answer to a request arrives a few pictures later, so do not force a key frame every time.
        let now = CMTimeGetSeconds(time)
        var key = wasIdle
        if !key, tc_sender_needs_key(sender, hevc, preview), now - (lastKey[preview] ?? -1) > 0.3 { key = true }
        if key { lastKey[preview] = now }

        waiting += 1
        encoder.encode(picture, at: time, key: key) { [weak self] sample in
            guard let self else { return }
            self.queue.async {
                self.waiting -= 1
                // The stream may have been switched off or restarted in the meantime.
                guard let sample, let current = self.sender, current == sender else { return }
                self.count(Int(tc_sender_send_packet(current, sample, hevc, preview, fps)), preview: preview)
            }
        }
    }

    private func count(_ sent: Int, preview: Bool) {
        guard sent >= 0 else { status.problem = "A picture could not be sent"; return }
        status.problem = nil
        bytes += sent
        if !preview { pictures += 1 }
    }
}
