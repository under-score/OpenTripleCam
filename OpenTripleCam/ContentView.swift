// ContentView.swift
// The screen: three camera windows, a transmit button in each, settings and lock below.
//
// USAGE
//   Circle at the top left of a window   starts or stops this stream (red = transmitting)
//   Gear                                 settings
//   Lock                                 dims the screen and blocks the buttons; tap anywhere to unlock with Face ID

import AVFoundation
import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var lock: LockController
    @State private var showSettings = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let fatal = model.fatal {
                Text(fatal).foregroundStyle(.white).multilineTextAlignment(.center).padding(40)
            } else {
                GeometryReader { space in
                    let upright = space.size.height > space.size.width
                    // One layout that changes its direction keeps the previews alive while the phone turns.
                    let windows = upright ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
                    VStack(spacing: upright ? 4 : 10) {
                        windows {
                            ForEach(Slot.allCases) { CameraWindow(slot: $0, upright: upright) }
                        }
                        .frame(maxHeight: .infinity)
                        bar
                    }
                }
                .padding(8)
            }
            if lock.locked { LockScreen() }
        }
        .statusBarHidden()
        .persistentSystemOverlays(lock.locked ? .hidden : .automatic)
        .defersSystemGestures(on: lock.locked ? .all : [])
        .preferredColorScheme(.dark)
        // Face ID uses the front camera hardware; make sure that the cameras run again afterwards.
        .onChange(of: lock.locked) { _, locked in if !locked { model.engine?.resume() } }
        .sheet(isPresented: $showSettings) { SettingsView(settings: model.settings, vendor: model.vendor) }
        .alert("Lock", isPresented: Binding(get: { lock.problem != nil }, set: { if !$0 { lock.problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(lock.problem ?? "")
        }
    }

    private var bar: some View {
        HStack(spacing: 16) {
            barButton("gearshape", "Settings") { showSettings = true }
            Text(message ?? (model.hx ? "NDI HX" : "Full NDI"))
                .font(.footnote)
                .foregroundStyle(message == nil ? Color.secondary : Color.orange)
                .lineLimit(2)
                .frame(maxWidth: .infinity)
            barButton(lock.locked ? "lock.fill" : "lock", "Lock screen") { lock.lock() }
        }
    }

    private func barButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.white).frame(width: 44, height: 44)
        }
        .accessibilityLabel(label)
    }

    /// The most urgent message only.
    private var message: String? {
        if let text = model.report.interruption { return text }
        if model.trialOver { return "NDI trial time of 5 minutes is over. Enter a vendor ID in the settings, or restart the app." }
        if model.hot { return "The device is hot. Lock the screen or choose 720p." }
        return model.report.note
    }
}

struct CameraWindow: View {
    @EnvironmentObject private var model: AppModel
    let slot: Slot
    let upright: Bool

    private var on: Bool { model.transmitting[slot.rawValue] }
    private var camera: CameraReport { model.report.cameras[slot.rawValue] }
    private var status: StreamStatus { model.status[slot.rawValue] }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { model.toggle(slot) } label: {
                HStack(spacing: 8) {
                    Image(systemName: on ? "circle.inset.filled" : "circle")
                        .font(.title3)
                        .foregroundStyle(on ? Color.red : Color.white)
                    Text(model.settings.name(slot)).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // A running stream can always be switched off, even after its camera was unplugged.
            .disabled(!model.hasCamera(slot) && !on)
            .opacity(model.hasCamera(slot) || on ? 1 : 0.4)
            .accessibilityLabel("Transmit \(model.settings.name(slot))")
            .accessibilityValue(on ? "on" : "off")

            ZStack {
                Color(white: 0.1)
                if camera.camera != nil, let engine = model.engine {
                    PreviewView(layer: engine.layers[slot.rawValue])
                } else {
                    Text(camera.detail).font(.footnote).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).padding(8)
                }
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .clipped()
            .overlay(Rectangle().strokeBorder(on ? Color.red : Color.clear, lineWidth: 2))
            .frame(maxWidth: .infinity)

            Text(line).font(.caption).foregroundStyle(status.problem == nil ? Color.secondary : Color.orange)
                .lineLimit(upright ? 1 : 2, reservesSpace: true)
        }
    }

    private var line: String {
        guard camera.camera != nil else { return on ? "On, but no camera" : "" }
        guard on else { return camera.detail }
        if let problem = status.problem { return problem }
        if status.receivers == 0 { return "Visible, nobody receives" }
        let rate = model.hx ? String(format: ", %.1f Mbit/s", status.megabit) : ""
        return "\(status.receivers) receiving, \(status.pictures) fps\(rate)"
    }
}

/// Shows the preview layer that belongs to the capture session.
struct PreviewView: UIViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer

    final class Host: UIView {
        var preview: CALayer?
        override func layoutSubviews() {
            super.layoutSubviews()
            layer.masksToBounds = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            preview?.frame = bounds
            CATransaction.commit()
        }
    }

    func makeUIView(context: Context) -> Host {
        let host = Host()
        host.isUserInteractionEnabled = false
        host.preview = layer
        host.layer.addSublayer(layer)
        return host
    }

    func updateUIView(_ host: Host, context: Context) {}
}

/// Invisible layer over everything. The dimmed pictures stay visible, but nothing below can be touched.
struct LockScreen: View {
    @EnvironmentObject private var lock: LockController

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .ignoresSafeArea()
            .onTapGesture { lock.unlock() }
            .onAppear { lock.phase(.active) }           // after a restart in the locked state
            .accessibilityElement()
            .accessibilityLabel("Screen locked. Tap to unlock.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { lock.unlock() }
    }
}
