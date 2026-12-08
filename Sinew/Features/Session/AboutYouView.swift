import SwiftUI
import SinewKit

/// The two things the engine needs before the first session: age and training experience.
struct AboutYouView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var age = 35
    @State private var experience: ExperienceLevel = .beginner
    @State private var didLoad = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $age, in: TrainingProfile.ageRange) {
                        LabeledContent("Age", value: "\(age)")
                    }
                } footer: {
                    Text("From 50, sessions start with a little less volume and longer rests.")
                }

                Section {
                    Picker("Training experience", selection: $experience) {
                        ForEach(ExperienceLevel.allCases, id: \.self) { level in
                            VStack(alignment: .leading) {
                                Text(level.title)
                                Text(level.detail)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .tag(level)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Training experience")
                } footer: {
                    Text("Sets how many sets you start with and which exercises you're offered.")
                }
            }
            .navigationTitle("About you")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.setAgeAndExperience(age: age, experience: experience)
                        dismiss()
                    }
                }
            }
            .onAppear {
                guard !didLoad else { return }
                didLoad = true
                age = model.profileStore.profile.age ?? age
                experience = model.profileStore.profile.experience ?? experience
            }
        }
    }
}

extension ExperienceLevel {
    var title: String {
        switch self {
        case .beginner: "New to strength training"
        case .intermediate: "1–3 years"
        case .advanced: "More than 3 years"
        }
    }

    var detail: String {
        switch self {
        case .beginner: "Less than a year of regular training"
        case .intermediate: "Regular training, comfortable with the main lifts"
        case .advanced: "Years of consistent, structured training"
        }
    }
}

#Preview {
    AboutYouView()
        .environment(AppModel.preview())
}
