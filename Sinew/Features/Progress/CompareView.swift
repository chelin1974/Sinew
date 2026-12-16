import SinewKit
import SwiftUI

/// Two check-ins side by side, or one over the other with a slider.
struct CompareView: View {
    @Environment(AppModel.self) private var model

    enum Mode: String, CaseIterable, Identifiable {
        case sideBySide = "Side by side"
        case slider = "Slider"
        var id: Self { self }
    }

    @State private var beforeID: UUID?
    @State private var afterID: UUID?
    @State private var pose: PhotoPose = .front
    @State private var mode: Mode = .sideBySide

    private var vault: PhotoVault { model.photoVault }

    var body: some View {
        Group {
            if let beforeID, let afterID, let before = vault.checkIn(beforeID), let after = vault.checkIn(afterID) {
                comparison(CheckInComparison.ordered(before, after))
            } else {
                ContentUnavailableView(
                    "Nothing to compare yet",
                    systemImage: "rectangle.split.2x1",
                    description: Text("Take at least two check-ins with the same pose.")
                )
            }
        }
        .navigationTitle("Compare")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: chooseDefaults)
    }

    private func comparison(_ pair: (before: PhotoCheckIn, after: PhotoCheckIn)) -> some View {
        let poses = pair.before.commonPoses(with: pair.after)
        let shownPose = poses.contains(pose) ? pose : poses.first

        return ScrollView {
            VStack(spacing: 16) {
                HStack {
                    checkInPicker("Before", selection: $beforeID)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    checkInPicker("After", selection: $afterID)
                }

                Picker("Pose", selection: $pose) {
                    ForEach(PhotoPose.allCases) { pose in
                        Text(pose.displayName).tag(pose)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Layout", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                if let shownPose {
                    let before = vault.image(pair.before.id, shownPose)
                    let after = vault.image(pair.after.id, shownPose)
                    switch mode {
                    case .sideBySide:
                        HStack(spacing: 4) {
                            PhotoFrame(image: before, caption: pair.before.takenAt.formatted(date: .abbreviated, time: .omitted))
                            PhotoFrame(image: after, caption: pair.after.takenAt.formatted(date: .abbreviated, time: .omitted))
                        }
                    case .slider:
                        SliderComparison(before: before, after: after)
                    }
                    if shownPose != pose {
                        Text("No \(pose.displayName.lowercased()) photo in both check-ins, so showing \(shownPose.displayName.lowercased()).")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("These check-ins have no pose in common.")
                        .foregroundStyle(.secondary)
                }

                summary(pair)
            }
            .padding()
        }
    }

    private func checkInPicker(_ title: String, selection: Binding<UUID?>) -> some View {
        Picker(title, selection: selection) {
            ForEach(vault.checkIns) { checkIn in
                Text(checkIn.takenAt.formatted(date: .abbreviated, time: .omitted))
                    .tag(Optional(checkIn.id))
            }
        }
        .pickerStyle(.menu)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func summary(_ pair: (before: PhotoCheckIn, after: PhotoCheckIn)) -> some View {
        let days = Calendar.current.dateComponents([.day], from: pair.before.takenAt, to: pair.after.takenAt).day ?? 0
        VStack(spacing: 4) {
            Text(days >= 14 ? "\(days / 7) weeks apart" : "\(days) days apart")
                .font(.subheadline)
            if let change = MeasurementSummary.change(from: pair.before.measurements, to: pair.after.measurements) {
                Text(change)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func chooseDefaults() {
        guard beforeID == nil || afterID == nil, let pair = CheckInComparison.defaultPair(vault.checkIns) else { return }
        beforeID = pair.before.id
        afterID = pair.after.id
        pose = pair.before.commonPoses(with: pair.after).first ?? .front
    }
}

/// A photo in a fixed 3:4 frame so both sides line up.
private struct PhotoFrame: View {
    let image: UIImage?
    let caption: String

    var body: some View {
        VStack(spacing: 4) {
            Color.secondary.opacity(0.1)
                .aspectRatio(3 / 4, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Image(systemName: "photo").foregroundStyle(.secondary)
                    }
                }
                .clipShape(.rect(cornerRadius: 8))
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// The later photo with the earlier one over it, revealed up to a draggable divider.
private struct SliderComparison: View {
    let before: UIImage?
    let after: UIImage?
    @State private var fraction: CGFloat = 0.5

    var body: some View {
        Color.secondary.opacity(0.1)
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay { photo(after) }
            .overlay {
                GeometryReader { geometry in
                    photo(before)
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: geometry.size.width * fraction)
                        }
                    Rectangle()
                        .fill(.white)
                        .frame(width: 2)
                        .shadow(radius: 2)
                        .position(x: geometry.size.width * fraction, y: geometry.size.height / 2)
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            fraction = (value.location.x / geometry.size.width).clamped(to: 0...1)
                        })
                }
            }
            .clipShape(.rect(cornerRadius: 8))
            .overlay(alignment: .bottom) {
                HStack {
                    Text("Before")
                    Spacer()
                    Text("After")
                }
                .font(.caption.bold())
                .foregroundStyle(.white)
                .shadow(radius: 2)
                .padding(8)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Before and after comparison")
            .accessibilityValue("\(Int(fraction * 100)) percent before")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: fraction = min(fraction + 0.1, 1)
                case .decrement: fraction = max(fraction - 0.1, 0)
                @unknown default: break
                }
            }
    }

    @ViewBuilder
    private func photo(_ image: UIImage?) -> some View {
        if let image {
            Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped()
        } else {
            Image(systemName: "photo").foregroundStyle(.secondary)
        }
    }
}
