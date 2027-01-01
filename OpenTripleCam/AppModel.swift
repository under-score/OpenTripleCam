// AppModel.swift
// State of the app: settings, the three transmit switches, figures for the screen.
//
// USAGE
//   model.start()              asks for the camera and starts everything
//   model.toggle(.front)       switches one stream on or off
//   model.enterBackground() / enterForeground()

import AVFoundation
import SwiftUI
import UIKit

final class AppModel: ObservableObject {
    @Published private(set) var settings = AppSettings.load()
    @Published private(set) var vendor = VendorID.load()
    @Published private(set) var transmitting: [Bool]
    @Published private(set) var status = [StreamStatus](repeating: StreamStatus(), count: Slot.allCases.count)
    @Published private(set) var report = EngineReport()
    @Published private(set) var fatal: String?
    @Published private(set) var hot = false
    @Published private(set) var trialOver = false

    let hx = tc_is_hx()
    let engine = CaptureEngine()

    private var started = false
    private var active = false
    private var timer: Timer?
    private var firstTransmission: Date?
    private static let switches = "transmitting"
    private static let trialSeconds = 300.0

    init() {
        let none = [Bool](repeating: false, count: Slot.allCases.count)
        let stored = UserDefaults.standard.array(forKey: AppModel.switches) as? [Bool]
        transmitting = AppSettings.load().resume && stored?.count == none.count ? stored! : none
    }

    func start() {
        guard !started else { return }
        started = true
        guard let engine else { fatal = "This device cannot run several cameras at the same time."; return }
        guard tc_start() else { fatal = "The NDI library could not be started."; return }
        engine.onReport = { [weak self] in self?.report = $0 }
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async { [self] in
                guard granted else {
                    fatal = "No access to the camera. Allow it in Settings, Privacy & Security, Camera."
                    return
                }
                active = true
                engine.apply(settings)
                startStreams()
                let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
                RunLoop.main.add(timer, forMode: .common)
                self.timer = timer
            }
        }
    }

    // MARK: Transmitting

    func hasCamera(_ slot: Slot) -> Bool { report.cameras[slot.rawValue].camera != nil }

    func toggle(_ slot: Slot) {
        guard let engine else { return }
        transmitting[slot.rawValue].toggle()
        UserDefaults.standard.set(transmitting, forKey: AppModel.switches)
        if transmitting[slot.rawValue] { startStream(slot) } else { engine.channels[slot.rawValue].stop() }
        refresh()
    }

    private func startStream(_ slot: Slot) {
        if firstTransmission == nil { firstTransmission = Date() }
        engine?.channels[slot.rawValue].start(name: settings.name(slot), vendor: hx ? vendor.json : nil)
    }

    private func startStreams() { for slot in Slot.allCases where transmitting[slot.rawValue] { startStream(slot) } }

    private func refresh() {
        hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        if hx, !vendor.isComplete, let first = firstTransmission {
            trialOver = Date().timeIntervalSince(first) > AppModel.trialSeconds
        }
        guard let engine else { return }
        for (i, channel) in engine.channels.enumerated() {
            channel.snapshot { [weak self] new in
                guard let self, self.status[i] != new else { return }
                self.status[i] = new
            }
        }
    }

    // MARK: AppSettings

    func change(_ new: AppSettings, vendor newVendor: VendorID) {
        let old = settings, oldVendor = vendor
        settings = new
        new.save()
        if newVendor != oldVendor {
            vendor = newVendor
            newVendor.save()
        }
        guard active, let engine else { return }
        var camerasOnly = new
        camerasOnly.names = old.names
        camerasOnly.resume = old.resume
        if camerasOnly != old { engine.apply(new) }
        for slot in Slot.allCases where transmitting[slot.rawValue] {
            // Only a new name or vendor ID needs a new stream; receivers have to reconnect then.
            if new.name(slot) != old.name(slot) || newVendor != oldVendor { startStream(slot) }
        }
    }

    // MARK: Background

    func enterBackground() {
        guard active, let engine else { return }
        active = false
        engine.pause()
        engine.channels.forEach { $0.stopAndWait() }
    }

    func enterForeground() {
        guard started, !active, timer != nil, let engine else { return }
        active = true
        engine.resume()
        startStreams()
    }
}
