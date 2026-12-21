import SwiftUI
import AVFoundation
import RCVisionCore

enum PreviewSelectionMode { case none, car, finishLine, boundary, infield, detectedBoundary, detectedInfield, detectedFinishLine }

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let orientationChanged: (AVCaptureVideoOrientation) -> Void
    var orientationOverride: AVCaptureVideoOrientation? = nil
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
        view.orientationOverride = orientationOverride
        view.selectionMode = selectionMode
        view.selected = selected
        view.setNeedsLayout()
    }
    static func dismantleUIView(_ view: PreviewSurface, coordinator: ()) { view.stopDisplayLink() }
}

final class PreviewSurface: UIView, UIGestureRecognizerDelegate {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var orientationChanged: (AVCaptureVideoOrientation) -> Void = { _ in }
    var stateProvider: () -> RaceDisplayState = { RaceDisplayState() }
    var selected: (TrackingCommand) -> Void = { _ in }
    var orientationOverride: AVCaptureVideoOrientation?
    var selectionMode = PreviewSelectionMode.none {
        didSet {
            guard oldValue != selectionMode else { return }
            dragStart = nil
            draftBox = selectionMode == .car ? stateProvider().visibleBox : nil
            draftLine = selectionMode == .detectedFinishLine ? stateProvider().snapshot.tape.proposal?.startFinish : selectionMode == .finishLine ? stateProvider().snapshot.lap.line : nil
            draftPoints = selectionMode == .detectedBoundary ? stateProvider().snapshot.tape.proposal?.outer.points ?? [] : selectionMode == .detectedInfield ? stateProvider().snapshot.tape.proposal?.infield?.points ?? [] : selectionMode == .boundary ? stateProvider().snapshot.boundary.outer?.points ?? [] : selectionMode == .infield ? stateProvider().snapshot.boundary.exclusions.first?.points ?? [] : []
            undoButton.isHidden = !selectingPolygon
            applyButton.isHidden = selectionMode == .none
            refreshDraft()
        }
    }
    private var selectingPolygon: Bool { selectionMode == .boundary || selectionMode == .infield || selectionMode == .detectedBoundary || selectionMode == .detectedInfield }
    private var draftPoints: [TrackPoint] = []
    private var originalPoints: [TrackPoint] = []
    private let undoButton = UIButton(type:.system)
    private let proposedLineLayer = CAShapeLayer()
    private let proposalLayer = CAShapeLayer()
    private let boundaryLayer = CAShapeLayer()
    private var draftBox: TrackBox?
    private var draftLine: FinishLine?
    private var originalBox: TrackBox?
    private var originalLine: FinishLine?
    private var editHandle = -1
    private let applyButton = UIButton(type:.system)
    private var lastOrientation: AVCaptureVideoOrientation?
    private let boxLayer = CAShapeLayer()
    private let lineLayer = CAShapeLayer()
    private let selectionLayer = CAShapeLayer()
    private var displayLink: CADisplayLink?
    private var dragStart: TrackPoint?
    override init(frame: CGRect) {
        super.init(frame: frame)
        for (shape, color) in [(proposedLineLayer, UIColor.systemPink), (proposalLayer, UIColor.cyan), (boundaryLayer, UIColor.systemOrange), (boxLayer, UIColor.green), (lineLayer, UIColor.yellow), (selectionLayer, UIColor.cyan)] {
            shape.strokeColor = color.cgColor; shape.fillColor = UIColor.clear.cgColor; shape.lineWidth = 2
            layer.addSublayer(shape)
        }
        selectionLayer.lineDashPattern = [5, 3]; proposalLayer.lineDashPattern = [6,4]
        applyButton.setTitle("Apply selection",for:.normal)
        applyButton.backgroundColor = UIColor.black.withAlphaComponent(0.8)
        applyButton.tintColor = .cyan; applyButton.layer.cornerRadius = 8
        applyButton.isHidden = true
        applyButton.addTarget(self,action:#selector(applySelection),for:.touchUpInside)
        addSubview(applyButton)
        undoButton.setTitle("Undo point",for:.normal); undoButton.backgroundColor = UIColor.black.withAlphaComponent(0.8)
        undoButton.tintColor = .cyan; undoButton.layer.cornerRadius = 8; undoButton.isHidden = true
        undoButton.addTarget(self,action:#selector(undoPoint),for:.touchUpInside); addSubview(undoButton)
        let pan = UIPanGestureRecognizer(target:self,action:#selector(selectRegion(_:))); pan.delegate = self; addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target:self,action:#selector(addPoint(_:))); tap.delegate = self; addGestureRecognizer(tap)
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
        for shape in [proposedLineLayer, proposalLayer, boundaryLayer, boxLayer, lineLayer, selectionLayer] { shape.frame = bounds }
        guard let interface = window?.windowScene?.interfaceOrientation else { return }
        let orientation: AVCaptureVideoOrientation
        if let orientationOverride { orientation = orientationOverride }
        else { switch interface {
        case .landscapeLeft: orientation = .landscapeLeft
        case .landscapeRight: orientation = .landscapeRight
        case .portraitUpsideDown: orientation = .portraitUpsideDown
        default: orientation = .portrait
        } }
        if let connection = preview.connection, connection.isVideoOrientationSupported { connection.videoOrientation = orientation }
        if lastOrientation != orientation { if lastOrientation != nil { draftBox = nil; draftLine = nil; draftPoints = []; dragStart = nil }; lastOrientation = orientation; orientationChanged(orientation) }
        applyButton.frame = CGRect(x:max(8,bounds.width-158),y:8,width:150,height:40)
        undoButton.frame = CGRect(x:8,y:8,width:110,height:40)
        refreshOverlay(); refreshDraft()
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
        let boundaryPath = UIBezierPath()
        for polygon in ([state.snapshot.boundary.outer].compactMap { $0 } + state.snapshot.boundary.exclusions) {
            guard let first = polygon.points.first else { continue }
            boundaryPath.move(to:location(first)); for p in polygon.points.dropFirst() { boundaryPath.addLine(to:location(p)) }; boundaryPath.close()
        }
        boundaryLayer.path = boundaryPath.cgPath
        let proposalPath = UIBezierPath()
        if let proposal = state.snapshot.tape.proposal {
            for polygon in [proposal.outer]+[proposal.infield].compactMap({$0}) {
                guard let first = polygon.points.first else { continue }
                proposalPath.move(to:location(first)); for p in polygon.points.dropFirst() { proposalPath.addLine(to:location(p)) }; proposalPath.close()
            }
        }
        proposalLayer.path = proposalPath.cgPath
        let gatePath = UIBezierPath()
        if let gate = state.snapshot.tape.proposal?.startFinish { gatePath.move(to:location(gate.a)); gatePath.addLine(to:location(gate.b)) }
        proposedLineLayer.path = gatePath.cgPath
        boxLayer.strokeColor = (state.fresh && state.snapshot.boundary.isOutside == true ? UIColor.red : UIColor.green).cgColor
        CATransaction.commit()
    }
    private func boxPoints(_ box: TrackBox) -> [TrackPoint] {
        [TrackPoint(x:box.x,y:box.y),TrackPoint(x:box.x+box.width,y:box.y),TrackPoint(x:box.x+box.width,y:box.y+box.height),TrackPoint(x:box.x,y:box.y+box.height),box.center]
    }
    private func refreshDraft() {
        let path = UIBezierPath()
        var handles: [TrackPoint] = []
        if selectionMode == .car, let box = draftBox {
            let a = location(TrackPoint(x:box.x,y:box.y)), b = location(TrackPoint(x:box.x+box.width,y:box.y+box.height))
            path.append(UIBezierPath(rect:CGRect(x:a.x,y:a.y,width:b.x-a.x,height:b.y-a.y)))
            handles = boxPoints(box)
        } else if (selectionMode == .finishLine || selectionMode == .detectedFinishLine), let line = draftLine {
            path.move(to:location(line.a)); path.addLine(to:location(line.b))
            handles = [line.a,line.b,TrackPoint(x:(line.a.x+line.b.x)/2,y:(line.a.y+line.b.y)/2)]
        }
        if selectingPolygon {
            if let first = draftPoints.first { path.move(to:location(first)); for p in draftPoints.dropFirst() { path.addLine(to:location(p)) }; if draftPoints.count >= 3 { path.close() } }
            handles = polygonHandles(draftPoints)
        }
        for handle in handles {
            let p = location(handle)
            path.append(UIBezierPath(ovalIn:CGRect(x:p.x-7,y:p.y-7,width:14,height:14)))
        }
        selectionLayer.path = selectionMode == .none ? nil : path.cgPath
        applyButton.isEnabled = selectingPolygon ? TrackPolygon(points:draftPoints).isValid : selectionMode == .car ? draftBox?.isValid == true : draftLine?.isValid == true
        undoButton.isEnabled = !draftPoints.isEmpty
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { !(touch.view is UIControl) }
    private func polygonHandles(_ points: [TrackPoint]) -> [TrackPoint] {
        guard points.count >= 3 else { return points }
        return points + [TrackPoint(x:points.map(\.x).reduce(0,+)/Double(points.count),y:points.map(\.y).reduce(0,+)/Double(points.count))]
    }
    @objc private func undoPoint() { if !draftPoints.isEmpty { draftPoints.removeLast(); refreshDraft() } }
    @objc private func addPoint(_ gesture: UITapGestureRecognizer) {
        guard selectingPolygon, draftPoints.count < 32, let point = normalized(gesture.location(in:self)) else { return }
        let touch = gesture.location(in:self)
        guard !polygonHandles(draftPoints).contains(where:{ hypot(location($0).x-touch.x,location($0).y-touch.y) < 18 }) else { return }
        draftPoints.append(point); refreshDraft()
    }
    @objc private func applySelection() {
        let command = selectingPolygon ? TrackingCommand(action:selectionMode == .detectedBoundary ? "tapeBoundary" : selectionMode == .detectedInfield ? "tapeInfield" : selectionMode == .boundary ? "boundary" : "infield",polygon:TrackPolygon(points:draftPoints)) : selectionMode == .car ? TrackingCommand(action:"select",box:draftBox) : TrackingCommand(action:selectionMode == .detectedFinishLine ? "tapeLine" : "line",line:draftLine)
        if command.isValid { selected(command) }
    }
    @objc private func selectRegion(_ gesture: UIPanGestureRecognizer) {
        guard selectionMode != .none else { return }
        let rect = videoRect, touch = gesture.location(in:self)
        guard rect.width > 0, rect.height > 0 else { return }
        let point = TrackPoint(x:max(0,min(1,(touch.x-rect.minX)/rect.width)),y:max(0,min(1,(touch.y-rect.minY)/rect.height)))
        if gesture.state == .began {
            guard normalized(touch) != nil else { return }
            if selectingPolygon {
                originalPoints = draftPoints
                let handles = polygonHandles(draftPoints)
                editHandle = handles.enumerated().min(by:{ hypot(location($0.element).x-touch.x,location($0.element).y-touch.y) < hypot(location($1.element).x-touch.x,location($1.element).y-touch.y) }).flatMap { hypot(location($0.element).x-touch.x,location($0.element).y-touch.y) < 32 ? $0.offset : nil } ?? -1
                dragStart = editHandle >= 0 ? point : nil
                return
            }
            dragStart = point; originalBox = draftBox; originalLine = draftLine; editHandle = -1
            let handles = selectionMode == .car ? draftBox.map(boxPoints) ?? [] : draftLine.map { [$0.a,$0.b,TrackPoint(x:($0.a.x+$0.b.x)/2,y:($0.a.y+$0.b.y)/2)] } ?? []
            if let nearest = handles.enumerated().min(by:{ hypot(location($0.element).x-touch.x,location($0.element).y-touch.y) < hypot(location($1.element).x-touch.x,location($1.element).y-touch.y) }), hypot(location(nearest.element).x-touch.x,location(nearest.element).y-touch.y) < 32 { editHandle = nearest.offset }
            else if selectionMode == .car, let box = draftBox, point.x >= box.x && point.x <= box.x+box.width && point.y >= box.y && point.y <= box.y+box.height { editHandle = 4 }
        }
        guard let start = dragStart else { return }
        if selectingPolygon {
            if gesture.state == .cancelled { draftPoints = originalPoints; dragStart = nil }
            else if editHandle < originalPoints.count { draftPoints[editHandle] = point }
            else {
                let dx = max(-(originalPoints.map(\.x).min() ?? 0),min(1-(originalPoints.map(\.x).max() ?? 1),point.x-start.x))
                let dy = max(-(originalPoints.map(\.y).min() ?? 0),min(1-(originalPoints.map(\.y).max() ?? 1),point.y-start.y))
                draftPoints = originalPoints.map { TrackPoint(x:$0.x+dx,y:$0.y+dy) }
            }
            refreshDraft(); if gesture.state == .ended { dragStart = nil }; return
        }
        if gesture.state == .cancelled { draftBox = originalBox; draftLine = originalLine; dragStart = nil; refreshDraft(); return }
        if selectionMode == .finishLine || selectionMode == .detectedFinishLine {
            if editHandle >= 0, let line = originalLine {
                if editHandle == 0 { draftLine = FinishLine(a:point,b:line.b) }
                else if editHandle == 1 { draftLine = FinishLine(a:line.a,b:point) }
                else {
                    let dx = max(-min(line.a.x,line.b.x),min(1-max(line.a.x,line.b.x),point.x-start.x))
                    let dy = max(-min(line.a.y,line.b.y),min(1-max(line.a.y,line.b.y),point.y-start.y))
                    draftLine = FinishLine(a:TrackPoint(x:line.a.x+dx,y:line.a.y+dy),b:TrackPoint(x:line.b.x+dx,y:line.b.y+dy))
                }
            } else { draftLine = FinishLine(a:start,b:point) }
        } else if editHandle == 4, let box = originalBox {
            draftBox = TrackBox(x:max(0,min(1-box.width,box.x+point.x-start.x)),y:max(0,min(1-box.height,box.y+point.y-start.y)),width:box.width,height:box.height)
        } else {
            let anchor = editHandle >= 0 && originalBox != nil ? boxPoints(originalBox!)[(editHandle+2)%4] : start
            draftBox = TrackBox(x:min(anchor.x,point.x),y:min(anchor.y,point.y),width:abs(anchor.x-point.x),height:abs(anchor.y-point.y))
        }
        refreshDraft()
        if gesture.state == .ended { dragStart = nil }
    }
}
