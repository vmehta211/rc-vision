import SwiftUI
import AVFoundation

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let orientationChanged: (AVCaptureVideoOrientation) -> Void
    func makeUIView(context: Context) -> PreviewSurface {
        let view = PreviewSurface()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspect
        view.orientationChanged = orientationChanged
        return view
    }
    func updateUIView(_ view: PreviewSurface, context: Context) { view.setNeedsLayout() }
}

final class PreviewSurface: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var orientationChanged: (AVCaptureVideoOrientation) -> Void = { _ in }
    private var lastOrientation: AVCaptureVideoOrientation?
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let interface = window?.windowScene?.interfaceOrientation else { return }
        let orientation: AVCaptureVideoOrientation
        switch interface {
        case .landscapeLeft: orientation = .landscapeLeft
        case .landscapeRight: orientation = .landscapeRight
        case .portraitUpsideDown: orientation = .portraitUpsideDown
        default: orientation = .portrait
        }
        if let connection = preview.connection, connection.isVideoOrientationSupported { connection.videoOrientation = orientation }
        if lastOrientation != orientation { lastOrientation = orientation; orientationChanged(orientation) }
    }
}
