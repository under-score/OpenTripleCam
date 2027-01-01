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
                    NavigationLink("Donation") { DonationView() }
                }

                Section {
                    // The link opens Safari, which would end the transmission.
                    if let url = URL(string: "https://ndi.video") {
                        Link("ndi.video", destination: url).disabled(model.transmitting.contains(true))
                    }
                } header: {
                    Text("About NDI®")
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

/// Opened from the settings. The links lead to pages that explain how to donate.
struct DonationView: View {
    @EnvironmentObject private var model: AppModel

    private static let pages = [
        ("Zachäuskirche Gröbenzell", "https://www.zachaeuskirche.de/hilfe-finden-und-helfen/freundeskreis-matema"),
        ("Hochschulseelsorge Hof", "https://hochschulseelsorge-hof.de/page-00002/andy-fuerch-projekt/page/"),
        ("Berliner Missionswerk, for the hospital", "https://www.berliner-missionswerk.de/projekte-spenden/afrika/tansania-hospital-matema")
    ]

    // A link opens Safari. In the background iOS would stop the cameras and with them the streams.
    private var isBusy: Bool { model.transmitting.contains(true) }

    var body: some View {
        Form {
            Section("Andi Fürch Houses, Matema, Tanzania") {
                Text("The Andi Fürch Houses are homes for the staff of the hospital in Matema on Lake Nyasa. Donations to the project have also paid for a children's ward and an intensive care unit there.")
            }
            Section {
                ForEach(DonationView.pages, id: \.0) { page in
                    if let url = URL(string: page.1) { Link(page.0, destination: url).disabled(isBusy) }
                }
            } header: {
                Text("How to donate")
            } footer: {
                Text(isBusy ? "The links open Safari and are locked while a stream is on."
                            : "The links open Safari. The account for donations is given on each page.")
            }
        }
        .navigationTitle("Donation")
        .navigationBarTitleDisplayMode(.inline)
    }
}
