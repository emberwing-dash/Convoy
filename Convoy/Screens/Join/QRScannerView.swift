// QRScannerView.swift — camera QR reader, shown in a compact bottom sheet (QRScanSheet).
import SwiftUI
import AVFoundation

struct QRScannerView: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    var onCodeScanned: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerViewController {
        let vc = ScannerViewController()
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: ScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    class Coordinator: NSObject, ScannerViewControllerDelegate {
        let parent: QRScannerView
        init(_ parent: QRScannerView) { self.parent = parent }

        func didFind(code: String) {
            parent.onCodeScanned(code)
            parent.isPresented = false
        }
    }
}

protocol ScannerViewControllerDelegate: AnyObject {
    func didFind(code: String)
}

class ScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    weak var delegate: ScannerViewControllerDelegate?
    var captureSession: AVCaptureSession!
    var previewLayer: AVCaptureVideoPreviewLayer!

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        captureSession = AVCaptureSession()

        guard let videoCaptureDevice = AVCaptureDevice.default(for: .video) else { return }
        let videoInput: AVCaptureDeviceInput
        do { videoInput = try AVCaptureDeviceInput(device: videoCaptureDevice) }
        catch { return }

        if (captureSession.canAddInput(videoInput)) { captureSession.addInput(videoInput) }
        else { return }

        let metadataOutput = AVCaptureMetadataOutput()
        if (captureSession.canAddOutput(metadataOutput)) {
            captureSession.addOutput(metadataOutput)
            metadataOutput.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
            metadataOutput.metadataObjectTypes = [.qr]
        } else { return }

        previewLayer = AVCaptureVideoPreviewLayer(session: captureSession)
        previewLayer.frame = view.layer.bounds
        previewLayer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(previewLayer)

        DispatchQueue.global(qos: .userInitiated).async {
            self.captureSession.startRunning()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if captureSession?.isRunning == true {
            DispatchQueue.global(qos: .userInitiated).async { self.captureSession.stopRunning() }
        }
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        previewLayer?.frame = view.layer.bounds
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        if let metadataObject = metadataObjects.first {
            guard let readableObject = metadataObject as? AVMetadataMachineReadableCodeObject else { return }
            guard let stringValue = readableObject.stringValue else { return }
            AudioServicesPlaySystemSound(SystemSoundID(kSystemSoundID_Vibrate))
            captureSession.stopRunning()
            delegate?.didFind(code: stringValue)
        }
    }
}

/// Bottom sheet: title, a rounded viewfinder with corner brackets and a sweeping line, and a hint.
struct QRScanSheet: View {
    @Binding var isPresented: Bool
    var title = "Scan ride QR"
    var subtitle = "Point at the code on the organiser's phone"
    var hint = "The code fills in by itself"
    var onCodeScanned: (String) -> Void
    @State private var sweep = false
    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)
    private let hasCamera = AVCaptureDevice.default(for: .video) != nil

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).cvText(20, .bold, inter: true)
                    Text(subtitle).cvText(13, color: CV.muted, inter: true)
                }
                Spacer()
                Button { isPresented = false } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(CV.text)
                        .frame(width: 34, height: 34).liquidGlass(Circle())
                }
                .buttonStyle(.plain).accessibilityLabel("Close")
            }
            .padding(.horizontal, 22).padding(.top, 22)

            viewfinder.padding(.top, 20)

            HStack(spacing: 6) {
                Image(systemName: "qrcode").font(.system(size: 12, weight: .semibold))
                Text(hint).cvText(13, .medium, inter: true)
            }
            .foregroundStyle(CV.muted).padding(.top, 16)
            Spacer(minLength: 0)
        }
        .presentationDetents([.height(520)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .presentationBackground(CV.bg)
        .task {
            if access == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
                access = AVCaptureDevice.authorizationStatus(for: .video)
            }
        }
    }

    private var viewfinder: some View {
        let size: CGFloat = 300
        return ZStack {
            if hasCamera && access == .authorized {
                QRScannerView(isPresented: $isPresented, onCodeScanned: onCodeScanned)
                // Sweeping scan line
                LinearGradient(colors: [CV.accent.opacity(0), CV.accent.opacity(0.9), CV.accent.opacity(0)], startPoint: .leading, endPoint: .trailing)
                    .frame(height: 2).padding(.horizontal, 30)
                    .shadow(color: CV.accent, radius: 6)
                    .offset(y: sweep ? size / 2 - 40 : -size / 2 + 40)
                    .onAppear { withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) { sweep = true } }
            } else {
                Color.white.opacity(0.04)
                VStack(spacing: 10) {
                    Image(systemName: access == .denied || access == .restricted ? "video.slash.fill" : "camera.fill")
                        .font(.system(size: 28, weight: .semibold)).foregroundStyle(CV.muted)
                    Text(!hasCamera ? "No camera on this device" : access == .notDetermined ? "Waiting for camera access…" : "Camera access is off")
                        .cvText(15, .semibold, inter: true)
                    if hasCamera, access == .denied || access == .restricted {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        .cvText(14, .semibold, color: CV.accent, inter: true)
                    }
                }
                .padding(20).multilineTextAlignment(.center)
            }
            Corners().stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .padding(18)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
    }

    /// Four rounded corner brackets.
    private struct Corners: Shape {
        func path(in r: CGRect) -> Path {
            let l: CGFloat = 34, c: CGFloat = 14
            var p = Path()
            for (x, y, dx, dy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0), (r.minX, r.maxY, 1.0, -1.0), (r.maxX, r.maxY, -1.0, -1.0)] {
                p.move(to: CGPoint(x: x, y: y + dy * l))
                p.addLine(to: CGPoint(x: x, y: y + dy * c))
                p.addQuadCurve(to: CGPoint(x: x + dx * c, y: y), control: CGPoint(x: x, y: y))
                p.addLine(to: CGPoint(x: x + dx * l, y: y))
            }
            return p
        }
    }
}
