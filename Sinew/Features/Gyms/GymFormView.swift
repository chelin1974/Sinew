import SwiftUI
import UIKit
import SinewKit

/// Add a gym, or edit an existing gym's name and location.
struct GymFormView: View {
    enum Mode: Equatable {
        case add
        case edit(Gym)
    }

    let mode: Mode

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var presetID = "commercial-gym"
    @State private var location: GymLocation?
    @State private var isLocating = false
    @State private var locationMessage: String?
    @State private var showSettingsLink = false
    @State private var confirmingDelete = false

    init(mode: Mode) {
        self.mode = mode
        if case .edit(let gym) = mode {
            _name = State(initialValue: gym.name)
            _location = State(initialValue: gym.location)
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("For example, Main gym", text: $name)
                        .textInputAutocapitalization(.words)
                }

                if mode == .add, let presets = model.library?.presets, !presets.isEmpty {
                    Section {
                        Picker("Equipment", selection: $presetID) {
                            ForEach(presets) { preset in
                                Text(preset.name).tag(preset.id)
                            }
                        }
                    } footer: {
                        Text("A starting list. You can mark machines that aren't there later.")
                    }
                }

                Section {
                    locationRow
                } header: {
                    Text("Location")
                } footer: {
                    Text("Sinew uses this to recognise the gym when you open the app. It's stored only on your phone.")
                }

                if case .edit = mode {
                    Section {
                        Button("Delete gym", role: .destructive) {
                            confirmingDelete = true
                        }
                    }
                }
            }
            .navigationTitle(mode == .add ? "Add gym" : "Edit gym")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(trimmedName.isEmpty)
                }
            }
            .confirmationDialog("Delete this gym?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive, action: delete)
            }
        }
    }

    @ViewBuilder
    private var locationRow: some View {
        if location != nil {
            Label("Location saved", systemImage: "mappin.circle.fill")
            Button("Update to my current location") {
                Task { await captureLocation() }
            }
            .disabled(isLocating)
            Button("Remove location", role: .destructive) {
                location = nil
            }
        } else {
            Button {
                Task { await captureLocation() }
            } label: {
                Label("Use my current location", systemImage: "location")
            }
            .disabled(isLocating)
        }

        if isLocating {
            HStack(spacing: 8) {
                ProgressView()
                Text("Finding your location…").foregroundStyle(.secondary)
            }
        }
        if let locationMessage {
            Text(locationMessage)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        if showSettingsLink, let url = URL(string: UIApplication.openSettingsURLString) {
            Link("Open Settings", destination: url)
        }
    }

    private func captureLocation() async {
        isLocating = true
        locationMessage = nil
        showSettingsLink = false
        defer { isLocating = false }

        switch await model.captureLocationForGym() {
        case .captured(let captured):
            location = captured
        case .denied:
            locationMessage = "Location access is off for Sinew. Turn it on in Settings to save where this gym is."
            showSettingsLink = true
        case .unavailable:
            locationMessage = "Couldn't get your location. Try again in a moment."
        case .inaccurate(let metres):
            locationMessage = "Your location is only accurate to about \(metres) m right now. Try again near a window or outside."
        }
    }

    private func save() {
        switch mode {
        case .add:
            let gym: Gym
            if let preset = model.library?.preset(presetID) {
                gym = Gym(name: trimmedName, preset: preset, location: location)
            } else {
                gym = Gym(name: trimmedName, location: location)
            }
            model.gymStore.add(gym)
            model.selectGym(gym.id)
        case .edit(var gym):
            gym.name = trimmedName
            gym.location = location
            model.gymStore.update(gym)
        }
        dismiss()
    }

    private func delete() {
        if case .edit(let gym) = mode {
            model.gymStore.delete(gym.id)
        }
        dismiss()
    }
}

#Preview("Add") {
    GymFormView(mode: .add)
        .environment(AppModel.preview())
}
