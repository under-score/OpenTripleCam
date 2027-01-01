// OpenTripleCamApp.swift
// OpenTripleCam: sends up to three cameras of an iPhone or iPad as separate NDI streams.
//
// USAGE
//   Build      Open OpenTripleCam.xcodeproj, choose the scheme "OpenTripleCam HX" or "OpenTripleCam Full",
//              choose your team under Signing, run on the device. The simulator has no cameras.
//   Transmit   Tap the circle of a window. Red means transmitting.
//   Requires   iOS or iPadOS 17, Xcode 15 or later, and on the Mac
//              OpenTripleCam HX:    "/Library/NDI Advanced SDK for Apple"
//              OpenTripleCam Full:  "/Library/NDI SDK for Apple"

import SwiftUI
import UIKit

@main
struct OpenTripleCamApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var lock = LockController()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .environmentObject(lock)
                .onAppear { model.start() }
        }
        .onChange(of: phase) { _, new in
            lock.phase(new)
            switch new {
            case .active:
                UIApplication.shared.isIdleTimerDisabled = true      // the screen must not switch off by itself
                model.enterForeground()
            case .background:
                model.enterBackground()
            default:
                break                                                // for example while Face ID is asking
            }
        }
    }
}
