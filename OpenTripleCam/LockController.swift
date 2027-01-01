// LockController.swift
// Dims the screen to 10 percent and blocks all touches until the owner unlocks. Transmission continues.
//
// USAGE
//   lock.lock()          dims to 10 percent and blocks the buttons
//   lock.unlock()        asks for Face ID, Touch ID or the passcode of the device
//   lock.phase(...)      call for every change of the scene phase
//
// The lock survives a restart of the app. iOS does not let an app block the Home gesture or the
// side button; switch on Guided Access for that (see README).

import LocalAuthentication
import SwiftUI
import UIKit

final class LockController: ObservableObject {
    @Published private(set) var locked: Bool
    @Published private(set) var asking = false
    @Published var problem: String?

    private var context: LAContext?
    private var restore = false          // the normal brightness still has to be set
    private static let dimmed = 0.1
    private static let lockedKey = "locked", brightnessKey = "brightness"

    init() { locked = UserDefaults.standard.bool(forKey: LockController.lockedKey) }

    func lock() {
        // Without a passcode nobody could unlock again.
        var error: NSError?
        guard LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            problem = "Set a passcode for this device first. Without it the screen could not be unlocked."
            return
        }
        if let screen { UserDefaults.standard.set(Double(screen.brightness), forKey: LockController.brightnessKey) }
        UserDefaults.standard.set(true, forKey: LockController.lockedKey)
        restore = false
        locked = true
        dim()
    }

    func unlock() {
        guard locked, !asking else { return }
        asking = true
        brighten()                                   // otherwise the passcode field could not be read
        let context = LAContext()
        self.context = context
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock the camera screen") { success, _ in
            DispatchQueue.main.async { [self] in
                asking = false
                self.context = nil
                if success {
                    UserDefaults.standard.set(false, forKey: LockController.lockedKey)
                    locked = false
                    // iOS may ignore the brightness while Face ID is still in front, so phase() sets it once more.
                    restore = UIApplication.shared.applicationState != .active
                    brighten()
                } else {
                    dim()
                }
            }
        }
    }

    func phase(_ phase: ScenePhase) {
        guard locked else {
            if phase == .active, restore {
                restore = false
                brighten()
            }
            return
        }
        switch phase {
        case .active: if !asking { dim() }
        case .background: brighten()                 // other apps must not stay dark
        default: break
        }
    }

    private var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen
    }

    private func dim() {
        guard let screen else { return }
        screen.brightness = min(screen.brightness, CGFloat(LockController.dimmed))
    }

    private func brighten() {
        let stored = UserDefaults.standard.object(forKey: LockController.brightnessKey) as? Double
        screen?.brightness = CGFloat(max(stored ?? 0.5, 0.2))
    }
}
