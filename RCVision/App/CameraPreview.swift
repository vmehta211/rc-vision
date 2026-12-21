import SwiftUI
import AVFoundation
import RCVisionCore

enum PreviewSelectionMode { case none, car, finishLine }

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let orientationChanged: (AVCaptureVideoOrientation) -> Void
    let selectionMode: PreviewSelectionMode
    let race: RaceTrackingConsumer
    let selected: (TrackingCommand) -> Void
    func makeUIView(context: Context) -> PreviewSurface {
        let view = PreviewSurface()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspect
        view.orientationChanged = orientationChanged
        view.stateProvider = { race.viewState() }
        view.selected = selected
        return view
    }
    func updateUIView(_ view: PreviewSurface, context: Context) {
        view.selectionMode = selectionMode
        view.selected = selected
        view.setNeedsLayout()
    }
    static func dismantleUIView(_ view: PreviewSurface, coordinator: ()) { view.stopDisplayLink() }
}

final class PreviewSurface: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var orientationChanged: (AVCaptureVideoOrientation) -> Void = { _ in }
    var stateProvider: () -> RaceDisplayState = { RaceDisplayState() }
    var selected: (TrackingCommand) -> Void = { _ in }
    var selectionMode = PreviewSelectionMode.none { didSet { if selectionMode == .none { dragStart = nil; selectionLayer.path = nil } } }
    private var lastOrientation: AVCaptureVideoOrientation?
    private let boxLayer = CAShapeLayer()
    private let lineLayer = CAShapeLayer()
    private let selectionLayer = CAShapeLayer()
    private var displayLink: CADisplayLink?
    private var dragStart: TrackPoint?
    override init(frame: CGRect) {
        super.init(frame: frame)
        for (shape, color) in [(boxLayer, UIColor.green), (lineLayer, UIColor.yellow), (selectionLayer, UIColor.cyan)] {
            shape.strokeColor = color.cgColor; shape.fillColor = UIColor.clear.cgColor; shape.lineWidth = 2
            layer.addSublayer(shape)
        }
        selectionLayer.lineDashPattern = [5, 3]
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(selectRegion(_:))))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stopDisplayLink() }
        else if displayLink == nil {
            let link = CADisplayLink(target: self, selector: #selector(refreshOverlay))
            link.preferredFramesPerSecond = 20; link.add(to: .main, forMode: .common); displayLink = link
        }
    }
    func stopDisplayLink() { displayLink?.invalidate(); displayLink = nil }
    override func layoutSubviews() {
        super.layoutSubviews()
        for shape in [boxLayer, lineLayer, selectionLayer] { shape.frame = bounds }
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
        refreshOverlay()
    }
    private var videoRect: CGRect { preview.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1)) }
    private func location(_ point: TrackPoint) -> CGPoint {
        let rect = videoRect
        return CGPoint(x: rect.minX + point.x * rect.width, y: rect.minY + point.y * rect.height)
    }
    private func normalized(_ point: CGPoint) -> TrackPoint? {
        let rect = videoRect
        guard rect.width > 0, rect.height > 0, rect.contains(point) else { return nil }
        return TrackPoint(x: (point.x - rect.minX) / rect.width, y: (point.y - rect.minY) / rect.height)
    }
    @objc private func refreshOverlay() {
        let state = stateProvider()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if let box = state.visibleBox {
            let a = location(TrackPoint(x: box.x, y: box.y)), b = location(TrackPoint(x: box.x + box.width, y: box.y + box.height))
            boxLayer.path = UIBezierPath(rect: CGRect(x: a.x, y: a.y, width: b.x-a.x, height: b.y-a.y)).cgPath
        } else { boxLayer.path = nil }
        if let line = state.snapshot.lap.line {
            let path = UIBezierPath(); path.move(to: location(line.a)); path.addLine(to: location(line.b)); lineLayer.path = path.cgPath
        } else { lineLayer.path = nil }
        CATransaction.commit()
    }
    @objc private func selectRegion(_ gesture: UIPanGestureRecognizer) {
        guard selectionMode != .none else { return }
        let point = normalized(gesture.location(in: self))
        if gesture.state == .began { dragStart = point }
        guard let start = dragStart, let point else { if gesture.state == .ended { dragStart = nil; selectionLayer.path = nil }; return }
        let path = UIBezierPath()
        let a = location(start), b = location(point)
        if selectionMode == .finishLine { path.move(to: a); path.addLine(to: b) }
        else { path.append(UIBezierPath(rect: CGRect(x: min(a.x,b.x), y: min(a.y,b.y), width: abs(a.x-b.x), height: abs(a.y-b.y)))) }
        selectionLayer.path = path.cgPath
        if gesture.state == .ended {
            let command: TrackingCommand
            if selectionMode == .finishLine { command = TrackingCommand(action: "line", line: FinishLine(a: start, b: point)) }
            else { command = TrackingCommand(action: "select", box: TrackBox(x: min(start.x,point.x), y: min(start.y,point.y), width: abs(start.x-point.x), height: abs(start.y-point.y))) }
            dragStart = nil; selectionLayer.path = nil
            if command.isValid { selected(command) }
        }
        if gesture.state == .cancelled { dragStart = nil; selectionLayer.path = nil }
    }
}
