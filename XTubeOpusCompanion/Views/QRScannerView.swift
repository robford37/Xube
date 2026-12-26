import AVFoundation
import SwiftUI
import UIKit

struct QRScannerView: View {
    /// Return `false` to ignore the code and keep scanning.
    let onCode: (String) -> Bool

    private enum Access {
        case undetermined, granted, denied, unavailable
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var access = Access.undetermined
    @State private var wrongCode = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch access {
            case .undetermined:
                ProgressView()
            case .granted:
                CameraPreview { code in
                    let accepted = onCode(code)
                    wrongCode = !accepted
                    return accepted
                }
                .ignoresSafeArea()
                ScannerOverlay(message: wrongCode ? "That isn’t an Xube code. Try the one on your TV." : "Point at the code on your TV")
            case .denied:
                LinkEntryView(
                    title: "Camera access is off",
                    detail: "Allow the camera in Settings, or paste the address from the TV’s sign-in page.",
                    showsSettings: true, onSubmit: onCode
                )
            case .unavailable:
                LinkEntryView(
                    title: "No camera here",
                    detail: "Paste the address from the TV’s QR code instead.",
                    showsSettings: false, onSubmit: onCode
                )
            }
        }
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .font(.body.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
                .padding(20)
        }
        .task { await checkAccess() }
        .onChange(of: scenePhase) { _, phase in
            // Someone may be coming back from switching the permission on in Settings.
            if phase == .active { Task { await checkAccess() } }
        }
    }

    private func checkAccess() async {
        guard AVCaptureDevice.default(for: .video) != nil else {
            access = .unavailable
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            access = .granted
        case .notDetermined:
            access = await AVCaptureDevice.requestAccess(for: .video) ? .granted : .denied
        default:
            access = .denied
        }
    }
}

private struct ScannerOverlay: View {
    let message: String

    @State private var isAtBottom = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let side: CGFloat = 270

    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .overlay {
                    RoundedRectangle(cornerRadius: 34, style: .continuous)
                        .frame(width: side, height: side)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()

            CornerBrackets(length: 46, radius: 34)
                .stroke(CompanionTheme.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .frame(width: side, height: side)

            if !reduceMotion {
                Capsule()
                    .fill(LinearGradient(colors: [.clear, CompanionTheme.accent, .clear], startPoint: .leading, endPoint: .trailing))
                    .frame(width: side - 40, height: 3)
                    .shadow(color: CompanionTheme.accent, radius: 10)
                    .offset(y: isAtBottom ? side / 2 - 28 : 28 - side / 2)
                    .animation(.easeInOut(duration: 1.7).repeatForever(autoreverses: true), value: isAtBottom)
            }

            Text(message)
                .font(.headline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
                .offset(y: side / 2 + 56)
        }
        .onAppear { isAtBottom = true }
        .allowsHitTesting(false)
    }
}

private struct CornerBrackets: Shape {
    let length: CGFloat
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        // One bracket, drawn at each corner by mirroring it.
        for (mirrorX, mirrorY) in [(false, false), (true, false), (true, true), (false, true)] {
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: mirrorX ? rect.maxX - x : rect.minX + x, y: mirrorY ? rect.maxY - y : rect.minY + y)
            }
            path.move(to: point(0, radius + length))
            path.addLine(to: point(0, radius))
            path.addQuadCurve(to: point(radius, 0), control: point(0, 0))
            path.addLine(to: point(radius + length, 0))
        }
        return path
    }
}

/// Stands in for the camera when there isn't one, such as in the Simulator.
private struct LinkEntryView: View {
    let title: String
    let detail: String
    let showsSettings: Bool
    let onSubmit: (String) -> Bool

    @State private var text = ""
    @State private var isInvalid = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "qrcode").font(.system(size: 54, weight: .light)).foregroundStyle(CompanionTheme.accent)
            Text(title).font(.title2.weight(.bold))
            Text(detail).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
            TextField("http://192.168.1.20:50000/?code=ABC-123", text: $text)
                .font(.callout.monospaced())
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(submit)
                .padding(14)
                .background(CompanionTheme.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if isInvalid {
                Text("That isn’t an Xube pairing address.").font(.subheadline).foregroundStyle(CompanionTheme.warning)
            }
            Button("Connect", action: submit).buttonStyle(PrimaryButtonStyle()).disabled(text.isEmpty)
            if showsSettings, let settings = URL(string: UIApplication.openSettingsURLString) {
                Link("Open Settings", destination: settings).font(.body.weight(.medium)).frame(minHeight: 44)
            }
        }
        .padding(28)
        .frame(maxWidth: 480)
    }

    private func submit() {
        isInvalid = !onSubmit(text)
    }
}

// MARK: - Camera

private struct CameraPreview: UIViewRepresentable {
    let onCode: (String) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.videoGravity = .resizeAspectFill
        view.previewLayer.session = context.coordinator.camera.session
        context.coordinator.camera.start { [weak view] in
            // The connection that carries the rotation exists only once the camera is attached.
            Task { @MainActor [weak view] in view?.setNeedsLayout() }
        }
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        context.coordinator.onCode = onCode
    }

    static func dismantleUIView(_ view: PreviewView, coordinator: Coordinator) {
        coordinator.camera.stop()
    }

    @MainActor
    final class Coordinator {
        let camera = QRCamera()
        var onCode: (String) -> Bool
        private var isDone = false

        init(onCode: @escaping (String) -> Bool) {
            self.onCode = onCode
            camera.onCode = { [weak self] code in
                Task { @MainActor [weak self] in self?.found(code) }
            }
        }

        private func found(_ code: String) {
            guard !isDone else { return }
            isDone = onCode(code)
            if isDone { camera.stop() }
        }
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        // `layerClass` guarantees the type.
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        /// Keeps the picture upright on an iPad, which can be held any way up.
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let connection = previewLayer.connection, let orientation = window?.windowScene?.interfaceOrientation else { return }
            let angle: CGFloat = switch orientation {
            case .landscapeRight: 0
            case .landscapeLeft: 180
            case .portraitUpsideDown: 270
            default: 90
            }
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        }
    }
}

/// Runs the capture session on its own queue, because starting one blocks for up to a second.
/// Everything except `session`, which the preview layer reads, is confined to `queue`.
private final class QRCamera: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    /// Set once, before `start()`.
    var onCode: (@Sendable (String) -> Void)?

    private let queue = DispatchQueue(label: "com.electricrob.XTubeOpusCompanion.camera")
    private var isConfigured = false
    private var lastCode: (text: String, seenAt: Date)?

    func start(onStarted: @escaping @Sendable () -> Void) {
        queue.async {
            self.configure()
            if !self.session.isRunning { self.session.startRunning() }
            onStarted()
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func configure() {
        guard !isConfigured, let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return }
        let output = AVCaptureMetadataOutput()
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input), session.canAddOutput(output) else { return }
        session.addInput(input)
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: queue)
        // Only valid after the output has joined the session.
        output.metadataObjectTypes = [.qr]
        isConfigured = true
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection
    ) {
        guard let code = metadataObjects.lazy.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first else { return }
        // The same code is reported many times a second for as long as it is in view.
        if let lastCode, lastCode.text == code, Date().timeIntervalSince(lastCode.seenAt) < 2 { return }
        lastCode = (code, Date())
        onCode?(code)
    }
}
