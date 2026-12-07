import PhotosUI
import SinewKit
import SwiftUI

/// Taking a check-in: tips, then front, side and back photos, then optional measurements.
struct CheckInFlowView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    enum Step: Hashable {
        case tips
        case pose(PhotoPose)
        case measurements
    }

    @State private var step: Step = .tips
    @State private var photos: [PhotoPose: UIImage] = [:]
    @State private var weightText = ""
    @State private var waistText = ""
    @State private var errorMessage: String?
    @State private var isSaving = false

    private let units = BodyUnits.current

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .tips:
                    tips
                case .pose(let pose):
                    PoseStepView(
                        pose: pose,
                        ghost: ghost(for: pose),
                        image: Binding(get: { photos[pose] }, set: { photos[pose] = $0 }),
                        next: { advance(from: pose) }
                    )
                    .id(pose)
                case .measurements:
                    measurements
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    // MARK: Steps

    private var tips: some View {
        List {
            Section {
                Label("Same place, same light: facing a window works well. Avoid strong light from behind.", systemImage: "sun.max")
                Label("Prop your phone at about waist height, 2–3 metres away, and use the self-timer.", systemImage: "iphone")
                Label("Wear the same thing each time, such as shorts and a fitted top.", systemImage: "tshirt")
                Label("Same time of day, ideally in the morning before eating.", systemImage: "clock")
            } header: {
                Text("For photos you can compare")
            } footer: {
                Text("Photos stay on this phone. They're encrypted, left out of backups and never added to your photo library.")
            }

            Section {
                Button("Start") { step = .pose(.front) }
                    .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Check-in")
    }

    private var measurements: some View {
        Form {
            Section {
                measurementField("Weight", text: $weightText, unit: units.weightUnit, last: model.photoVault.latest?.measurements.weightKg.map(units.weightText))
                measurementField("Waist", text: $waistText, unit: units.waistUnit, last: model.photoVault.latest?.measurements.waistCm.map(units.waistText))
            } header: {
                Text("Measurements (optional)")
            } footer: {
                Text(measurementFooter)
            }

            if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }

            Section {
                Button {
                    Task { await save() }
                } label: {
                    if isSaving {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("Save check-in").frame(maxWidth: .infinity)
                    }
                }
                .disabled(isSaving || photos.isEmpty)

                if photos.isEmpty {
                    Text("Take at least one photo to save a check-in.")
                        .foregroundStyle(.secondary)
                    Button("Back to photos") { step = .pose(.front) }
                }
            }
        }
        .navigationTitle("Measurements")
        .onAppear {
            // Pre-fill this week's weight from Apple Health, if connected.
            if weightText.isEmpty, let kg = model.health.recentWeight() {
                weightText = units.inputText(units.displayWeight(kg))
            }
        }
    }

    private var measurementFooter: String {
        var text = "Measure your waist at the level of your belly button, after breathing out."
        if model.health.isConnected, model.health.savesWeight {
            text += " Your weight is also saved to Apple Health."
        }
        return text
    }

    private func measurementField(_ title: String, text: Binding<String>, unit: String, last: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                TextField("–", text: text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 100)
                Text(unit).foregroundStyle(.secondary)
            }
            if let last {
                Text("Last time: \(last)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Actions

    private func advance(from pose: PhotoPose) {
        let all = PhotoPose.allCases
        if let index = all.firstIndex(of: pose), index + 1 < all.count {
            step = .pose(all[index + 1])
        } else {
            step = .measurements
        }
    }

    private func ghost(for pose: PhotoPose) -> UIImage? {
        guard let latest = model.photoVault.latest, latest.has(pose) else { return nil }
        return model.photoVault.image(latest.id, pose)
    }

    private func save() async {
        errorMessage = nil
        let weight = units.parseWeight(weightText)
        let waist = units.parseWaist(waistText)
        if !weightText.trimmingCharacters(in: .whitespaces).isEmpty, weight == nil {
            errorMessage = "Weight isn't a number."
            return
        }
        if !waistText.trimmingCharacters(in: .whitespaces).isEmpty, waist == nil {
            errorMessage = "Waist isn't a number."
            return
        }
        let measurements = BodyMeasurements(weightKg: weight, waistCm: waist)
        guard measurements.isValid else {
            errorMessage = "Check the numbers: one looks too high or too low."
            return
        }

        isSaving = true
        defer { isSaving = false }
        do {
            try await model.saveCheckIn(photos: photos, measurements: measurements)
            dismiss()
        } catch let error as PhotoVault.VaultError {
            errorMessage = switch error {
            case .noPhotos: "Take at least one photo."
            case .invalidMeasurements: "Check the numbers: one looks too high or too low."
            case .unreadableImage: "One of the photos couldn't be read. Try taking it again."
            case .couldNotSave: "The photos couldn't be saved. Check your phone has free space."
            }
        } catch {
            errorMessage = "The check-in couldn't be saved."
        }
    }
}

/// One pose: the camera (or the library), then a look at the result.
private struct PoseStepView: View {
    let pose: PhotoPose
    let ghost: UIImage?
    @Binding var image: UIImage?
    let next: () -> Void

    @State private var cameraAllowed: Bool?
    @State private var pickerItem: PhotosPickerItem?
    @State private var pickerFailed = false

    var body: some View {
        Group {
            if let image {
                review(image)
            } else if CameraController.isAvailable, cameraAllowed == true {
                CameraCaptureView(pose: pose, ghost: ghost) { image = $0 }
            } else {
                noCamera
            }
        }
        .navigationTitle(pose.displayName)
        .toolbar {
            if image == nil {
                ToolbarItemGroup(placement: .primaryAction) {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Image(systemName: "photo.on.rectangle")
                    }
                    .accessibilityLabel("Choose from library")
                    Button("Skip", action: next)
                }
            }
        }
        .task {
            if CameraController.isAvailable, cameraAllowed == nil {
                cameraAllowed = await CameraController.requestAccess()
            }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let picked = UIImage(data: data) {
                    image = picked
                } else {
                    pickerFailed = true
                }
                pickerItem = nil
            }
        }
        .alert("That photo couldn't be loaded.", isPresented: $pickerFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    private func review(_ image: UIImage) -> some View {
        VStack(spacing: 16) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .clipShape(.rect(cornerRadius: 12))
                .padding(.horizontal)
            HStack {
                Button("Retake") { self.image = nil }
                    .buttonStyle(.bordered)
                Button("Use photo", action: next)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.vertical)
    }

    private var noCamera: some View {
        ContentUnavailableView {
            Label(pose.displayName, systemImage: "camera")
        } description: {
            VStack(spacing: 8) {
                Text(pose.instructions)
                if cameraAllowed == false {
                    Text("Camera access is off. Turn it on in Settings, or choose a photo from your library.")
                } else if !CameraController.isAvailable {
                    Text("This device has no camera. Choose a photo from your library instead.")
                }
            }
        } actions: {
            PhotosPicker("Choose from library", selection: $pickerItem, matching: .images)
                .buttonStyle(.borderedProminent)
            if cameraAllowed == false, let settings = URL(string: UIApplication.openSettingsURLString) {
                Link("Open Settings", destination: settings)
            }
            Button("Skip this pose", action: next)
        }
    }
}

#Preview {
    CheckInFlowView()
        .environment(AppModel.preview())
}
