// SettingsView.swift
// Settings behind the gear. Changes take effect with Done.
//
// USAGE
//   SettingsView(settings: model.settings, vendor: model.vendor)   shown as a sheet

import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var settings: AppSettings
    @State var vendor: VendorID

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Size", selection: $settings.height) {
                        ForEach(AppSettings.heights, id: \.self) { Text("\($0)p").tag($0) }
                    }
                    Picker("Pictures per second", selection: $settings.fps) {
                        ForEach(AppSettings.rates, id: \.self) { Text("\($0)").tag($0) }
                    }
                    if model.hx {
                        Picker("Codec", selection: $settings.hevc) {
                            Text("H.264").tag(false)
                            Text("HEVC").tag(true)
                        }
                        Picker("Data rate per stream", selection: $settings.megabit) {
                            ForEach(AppSettings.megabits, id: \.self) { Text("\($0) Mbit/s").tag($0) }
                        }
                    }
                } header: {
                    Text("Picture")
                } footer: {
                    Text("Always landscape. When the phone is held upright, the middle of the picture is sent, with less detail. The app reduces the size when the cameras are too much for the device.")
                }

                Section("Names in the network") {
                    ForEach(Slot.allCases) { slot in
                        TextField(AppSettings().names[slot.rawValue], text: $settings.names[slot.rawValue])
                            .autocorrectionDisabled()
                    }
                }

                Section {
                    Toggle("Transmit again after a restart", isOn: $settings.resume)
                }

                if model.hx {
                    Section {
                        TextField("Vendor name", text: $vendor.name).autocorrectionDisabled().textInputAutocapitalization(.never)
                        TextField("Vendor ID", text: $vendor.id).autocorrectionDisabled().textInputAutocapitalization(.never)
                    } header: {
                        Text("NDI license")
                    } footer: {
                        Text("Without a vendor ID from NDI, HX transmission is limited to 5 minutes. The ID is stored in the keychain of this device.")
                    }
                }

                Section {
                    // The link opens Safari, which would end the transmission.
                    if let url = URL(string: "https://ndi.video") {
                        Link("ndi.video", destination: url).disabled(model.transmitting.contains(true))
                    }
                } header: {
                    Text("About NDI")
                } footer: {
                    Text("NDI® is a registered trademark of Vizrt NDI AB. OpenTripleCam is not connected with Vizrt. The link is locked while a stream is on, because opening Safari would stop it.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        model.change(settings, vendor: vendor)
                        dismiss()
                    }
                }
            }
        }
    }
}
