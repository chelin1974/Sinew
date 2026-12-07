@preconcurrency import AVFoundation
import SwiftUI
import SinewKit
import UIKit

/// The camera for progress photos: a capture session with a photo output.
///
/// All session work happens on a private serial queue, as AVFoundation recommends.
/// Photos go straight to the caller, never to the shared photo library.
final class CameraController: NSObject, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.chelin1974.sinew.camera")
    private let output = AVCapturePhotoOutput()
    private var input: AVCaptureDeviceInput?
    private var pendingCapture: CheckedContinuation<Data?, Never>?

    /// Whether this device has a camera at all (the simulator doesn't).
    static var isAvailable: Bool {
        AVCaptureDevice.default(for: .video) != nil
    }

    /// Asks for camera access if needed. Returns whether it's allowed.
    static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }

    func start(position: AVCaptureDevice.Position) {
        queue.async { [self] in
            configure(position: position)
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    func switchCamera(to position: AVCaptureDevice.Position) {
        queue.async { [self] in configure(position: position) }
    }

    /// Takes a photo. Returns nil if it fails.
    func capture() async -> UIImage? {
        let data: Data? = await withCheckedContinuation { continuation in
            queue.async { [self] in
                guard pendingCapture == nil, session.isRunning else {
                    continuation.resume(returning: nil)
                    return
                }
                pendingCapture = continuation
                if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                    connection.videoRotationAngle = 90 // the app is portrait only
                }
                output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
            }
        }
        return data.flatMap(UIImage.init(data:))
    }

    /// Runs on `queue`.
    private func configure(position: AVCaptureDevice.Position) {
        guard input?.device.position != position || input == nil else { return }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
                ?? AVCaptureDevice.default(for: .video),
              let newInput = try? AVCaptureDeviceInput(device: device)
        else { return }

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        if let input { session.removeInput(input) }
        if session.canAddInput(newInput) {
            session.addInput(newInput)
            input = newInput
        }
        if !session.outputs.contains(output), session.canAddOutput(output) {
            session.addOutput(output)
            output.maxPhotoQualityPrioritization = .quality
        }
    }
}

extension CameraController: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        queue.async { [self] in
            pendingCapture?.resume(returning: data)
            pendingCapture = nil
        }
    }
}

/// The live camera image.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        var previewLayer: AVCaptureVideoPreviewLayer {
            // The layer class is set above, so this cast always succeeds.
            layer as! AVCaptureVideoPreviewLayer // swiftlint:disable:this force_cast
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
        }
    }
}

/// A body outline to stand inside, so photos line up from one check-in to the next.
struct PoseOutline: Shape {
    var isSide: Bool

    func path(in rect: CGRect) -> Path {
        // Coordinates are fractions of the frame; the figure fills about 80% of the height.
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        let shoulder: CGFloat = isSide ? 0.1 : 0.2
        let hip: CGFloat = isSide ? 0.09 : 0.14
        let arm: CGFloat = isSide ? 0.0 : 0.06

        var path = Path()
        // Head.
        path.addEllipse(in: CGRect(
            x: rect.minX + (0.5 - 0.07) * rect.width, y: rect.minY + 0.08 * rect.height,
            width: 0.14 * rect.width, height: 0.1 * rect.height
        ))
        // Body, from the left shoulder round to the right.
        path.move(to: point(0.5 - 0.04, 0.18))
        path.addLine(to: point(0.5 - shoulder, 0.23))
        path.addLine(to: point(0.5 - shoulder - arm, 0.5))
        path.addLine(to: point(0.5 - shoulder - arm + 0.04, 0.51))
        path.addLine(to: point(0.5 - hip, 0.33))
        path.addLine(to: point(0.5 - hip, 0.52))
        path.addLine(to: point(0.5 - hip + 0.01, 0.9))
        path.addLine(to: point(0.5 - 0.02, 0.9))
        path.addLine(to: point(0.5, 0.58))
        path.addLine(to: point(0.5 + 0.02, 0.9))
        path.addLine(to: point(0.5 + hip - 0.01, 0.9))
        path.addLine(to: point(0.5 + hip, 0.52))
        path.addLine(to: point(0.5 + hip, 0.33))
        path.addLine(to: point(0.5 + shoulder + arm - 0.04, 0.51))
        path.addLine(to: point(0.5 + shoulder + arm, 0.5))
        path.addLine(to: point(0.5 + shoulder, 0.23))
        path.addLine(to: point(0.5 + 0.04, 0.18))
        return path
    }
}

/// Full-screen camera with the pose outline, an optional ghost of the last photo, and a self-timer.
struct CameraCaptureView: View {
    let pose: PhotoPose
    /// The same pose from the previous check-in, shown faintly to line up with.
    let ghost: UIImage?
    let onCapture: (UIImage) -> Void

    @State private var camera = CameraController()
    @State private var position: AVCaptureDevice.Position = .back
    @State private var timerSeconds = 10
    @State private var countdown: Int?
    @State private var showGhost = true
    @State private var isCapturing = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreview(session: camera.session)
                .aspectRatio(3 / 4, contentMode: .fit)
                .overlay {
                    if showGhost, let ghost {
                        Image(uiImage: ghost)
                            .resizable()
                            .scaledToFill()
                            // The front camera preview is mirrored, so mirror the ghost to match.
                            .scaleEffect(x: position == .front ? -1 : 1)
                            .opacity(0.3)
                            .clipped()
                            .allowsHitTesting(false)
                    }
                }
                .overlay {
                    PoseOutline(isSide: pose == .side)
                        .stroke(.white.opacity(0.8), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                        .allowsHitTesting(false)
                }
                .overlay {
                    if let countdown {
                        Text("\(countdown)")
                            .font(.system(size: 120, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .shadow(radius: 8)
                    }
                }

            VStack {
                VStack(spacing: 4) {
                    Text(pose.displayName).font(.headline)
                    Text(pose.instructions).font(.footnote)
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .padding(10)
                .background(.black.opacity(0.5), in: .rect(cornerRadius: 10))
                .padding()

                Spacer()

                HStack(spacing: 24) {
                    Menu {
                        Picker("Timer", selection: $timerSeconds) {
                            Text("No timer").tag(0)
                            Text("5 seconds").tag(5)
                            Text("10 seconds").tag(10)
                        }
                    } label: {
                        Label(timerSeconds == 0 ? "Off" : "\(timerSeconds)s", systemImage: "timer")
                    }
                    .accessibilityLabel("Self-timer")

                    Button {
                        Task { await takePhoto() }
                    } label: {
                        Circle()
                            .strokeBorder(.white, lineWidth: 4)
                            .background(Circle().fill(.white.opacity(isCapturing ? 0.3 : 0.8)))
                            .frame(width: 72, height: 72)
                    }
                    .disabled(isCapturing)
                    .accessibilityLabel("Take photo")

                    Button {
                        position = position == .back ? .front : .back
                        camera.switchCamera(to: position)
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.camera")
                    }
                    .accessibilityLabel("Switch camera")
                }
                .font(.title3)
                .foregroundStyle(.white)
                .tint(.white)

                if ghost != nil {
                    Toggle("Show last photo", isOn: $showGhost)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 48)
                        .padding(.top, 8)
                }
            }
            .padding(.bottom)
        }
        .onAppear { camera.start(position: position) }
        .onDisappear { camera.stop() }
    }

    private func takePhoto() async {
        isCapturing = true
        defer {
            isCapturing = false
            countdown = nil
        }
        for remaining in stride(from: timerSeconds, to: 0, by: -1) {
            countdown = remaining
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { return }
        }
        countdown = nil
        if let image = await camera.capture() {
            onCapture(image)
        }
    }
}
