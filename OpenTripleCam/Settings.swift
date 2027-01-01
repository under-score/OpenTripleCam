// Settings.swift
// All stored choices, the choice of the camera format, and the vendor ID in the keychain.
//
// USAGE
//   let s = AppSettings.load(); s.save()
//   FormatChoice.best(of:height:fps:)   index of the most suitable camera format
//   VendorID.load() / save()            NDI vendor name and ID, stored in the keychain

import Foundation
import Security

enum Slot: Int, CaseIterable, Codable, Identifiable {
    case rear, front, uvc
    var id: Int { rawValue }
}

struct AppSettings: Codable, Equatable {
    var height = 1080
    var fps = 30
    var hevc = false
    var megabit = 10
    var names = ["Rear", "Front", "UVC"]
    var resume = false                         // transmit again after a restart of the app

    static let heights = [1080, 720]
    static let rates = [25, 30]
    static let megabits = [4, 6, 10, 16, 25]

    /// Two streams with the same name would hide each other, and an empty name is not allowed.
    func name(_ slot: Slot) -> String {
        let fallback = AppSettings().names[slot.rawValue]
        func clean(_ i: Int) -> String { names[i].trimmingCharacters(in: .whitespacesAndNewlines) }
        let mine = clean(slot.rawValue)
        if mine.isEmpty { return fallback }
        let taken = (0..<slot.rawValue).contains { clean($0).lowercased() == mine.lowercased() }
        return taken ? "\(mine) \(slot.rawValue + 1)" : mine
    }

    private static let key = "settings"

    static func load(from store: UserDefaults = .standard) -> AppSettings {
        guard let data = store.data(forKey: key),
              var s = try? JSONDecoder().decode(AppSettings.self, from: data),
              s.names.count == Slot.allCases.count else { return AppSettings() }
        if s.names[Slot.uvc.rawValue] == "Third" { s.names[Slot.uvc.rawValue] = "UVC" }     // default name up to build 4
        return s
    }

    func save(to store: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { store.set(data, forKey: AppSettings.key) }
    }
}

/// What matters about one format of a camera.
struct FormatChoice {
    var width: Int
    var height: Int
    var rates: [ClosedRange<Double>]
    var binned: Bool
    var plain420: Bool          // 8 bit 4:2:0, no conversion needed

    /// Distance between the wanted rate and what the format can do, 0 when it fits.
    func gap(_ fps: Int) -> Double {
        rates.map { r in
            let f = Double(fps)
            if f < r.lowerBound - 0.05 { return r.lowerBound - f }
            if f > r.upperBound + 0.05 { return f - r.upperBound }
            return 0
        }.min() ?? .infinity
    }

    /// Landscape only. Order of importance: 16:9, size, rate, 8 bit, low sensor load.
    static func best(of all: [FormatChoice], height: Int, fps: Int) -> Int? {
        func score(_ f: FormatChoice) -> [Double] {
            let wide = abs(Double(f.width) / Double(f.height) - 16.0 / 9.0) < 0.02 ? 0.0 : 1.0
            // A smaller picture is preferred to a larger one, which would cost more than was asked for.
            let size = f.height <= height ? Double(height - f.height) : Double(f.height - height) + 1000
            return [wide, size, f.gap(fps), f.plain420 ? 0 : 1, f.binned ? 0 : 1]
        }
        return all.indices
            .filter { all[$0].width > all[$0].height && all[$0].height > 0 && !all[$0].rates.isEmpty }
            .min { score(all[$0]).lexicographicallyPrecedes(score(all[$1])) }
    }
}

/// NDI hands out the vendor ID. Without it the Advanced SDK stops after five minutes on iOS.
struct VendorID: Codable, Equatable {
    var name = ""
    var id = ""

    var isComplete: Bool { !name.isEmpty && !id.isEmpty }

    /// Configuration for the NDI library, nil without a complete vendor ID.
    var json: String? {
        guard isComplete else { return nil }
        let object = ["ndi": ["vendor": ["name": name, "id": id]]]
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "org.opentriplecam.app",
         kSecAttrAccount as String: "ndi-vendor"]
    }

    static func load() -> VendorID {
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let v = try? JSONDecoder().decode(VendorID.self, from: data) else { return VendorID() }
        return v
    }

    func save() {
        SecItemDelete(VendorID.query as CFDictionary)
        guard !(name.isEmpty && id.isEmpty), let data = try? JSONEncoder().encode(self) else { return }
        var q = VendorID.query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
