import SinewKit
import SwiftUI

/// One check-in: its photos and measurements.
struct CheckInDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let checkInID: UUID

    @State private var isConfirmingDelete = false

    var body: some View {
        Group {
            if let checkIn = model.photoVault.checkIn(checkInID) {
                content(checkIn)
            } else {
                ContentUnavailableView("Check-in deleted", systemImage: "trash")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func content(_ checkIn: PhotoCheckIn) -> some View {
        List {
            Section {
                TabView {
                    ForEach(checkIn.poses) { pose in
                        VStack {
                            if let image = model.photoVault.image(checkIn.id, pose) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFit()
                            } else {
                                ContentUnavailableView("Photo unavailable", systemImage: "photo")
                            }
                            Text(pose.displayName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.bottom, 32)
                    }
                }
                .tabViewStyle(.page)
                .indexViewStyle(.page(backgroundDisplayMode: .always))
                .frame(height: 480)
                .listRowInsets(EdgeInsets())
            }

            if let summary = MeasurementSummary.text(checkIn.measurements) {
                Section("Measurements") {
                    Text(summary)
                }
            }

            PhotoReviewSection(checkIn: checkIn)

            Section {
                Button("Delete check-in", role: .destructive) {
                    isConfirmingDelete = true
                }
            }
        }
        .navigationTitle(checkIn.takenAt.formatted(date: .abbreviated, time: .omitted))
        .confirmationDialog("Delete this check-in?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete photos", role: .destructive) {
                Task {
                    await model.deleteCheckIn(checkIn.id)
                    dismiss()
                }
            }
        } message: {
            Text("Its photos and measurements are removed from this phone. This can't be undone.")
        }
    }
}
