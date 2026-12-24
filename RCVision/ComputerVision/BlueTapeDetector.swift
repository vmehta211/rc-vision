import Foundation
import AVFoundation
import CoreImage
import Metal
import Vision

public struct TapeProposal: Codable {
    public var outer: TrackPolygon
    public var infield: TrackPolygon?
    public var startFinish: FinishLine?
    public let timestamp: Double
    public let frameWidth: Int
    public let frameHeight: Int
    public let repairedGapPixels: Int
    public var markerComponents:Int? = nil
}
public struct TapeScanSnapshot: Codable {
    public var status = "idle"
    public var message = "Detect the track from its visible borders and cone markers"
    public var processingMS: Double?
    public var proposal: TapeProposal?
    public init() {}
}

/// Explicit one-shot calibration, not a per-frame workload. Original buffers stay untouched.
public final class BlueTapeDetector {
    public var onDiagnostics: ((String) -> Void)?
    public var onMask: ((CVPixelBuffer, Int) -> Void)?
    private let context: CIContext
    public init() {
        if let device = MTLCreateSystemDefaultDevice() { context = CIContext(mtlDevice:device,options:[.cacheIntermediates:false]) }
        else { context = CIContext(options:[.cacheIntermediates:false]) }
    }
    public func detect(_ source: CVPixelBuffer, timestamp: Double) throws -> TapeProposal {
        guard timestamp.isFinite else { throw TapeError.image }
        defer { context.clearCaches() }
        let sourceWidth = CVPixelBufferGetWidth(source), sourceHeight = CVPixelBufferGetHeight(source)
        let scale = min(1,640.0/Double(max(sourceWidth,sourceHeight)))
        let w = max(16,Int(Double(sourceWidth)*scale)), h = max(16,Int(Double(sourceHeight)*scale))
        var raw: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault,w,h,kCVPixelFormatType_32BGRA,[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&raw) == kCVReturnSuccess, let buffer = raw else { throw TapeError.image }
        context.render(CIImage(cvPixelBuffer:source).transformed(by:CGAffineTransform(scaleX:Double(w)/Double(sourceWidth),y:Double(h)/Double(sourceHeight))),to:buffer)
        CVPixelBufferLockBaseAddress(buffer,[])
        defer { CVPixelBufferUnlockBaseAddress(buffer,[]) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw TapeError.image }
        let bytes = base.assumingMemoryBound(to:UInt8.self), rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        // Local white balance compensates warm lamps/shadows using surrounding floor color.
        // Summed-area tables keep this bounded and independent of original camera resolution.
        let pitch = w+1
        var redSum = [Double](repeating:0,count:(w+1)*(h+1)), greenSum = redSum, blueSum = redSum
        for y in 0..<h {
            var r = 0.0, g = 0.0, b = 0.0
            for x in 0..<w {
                let i = y*rowBytes+x*4; r += Double(bytes[i+2])/255; g += Double(bytes[i+1])/255; b += Double(bytes[i])/255
                let j = (y+1)*pitch+x+1
                redSum[j] = redSum[j-pitch]+r; greenSum[j] = greenSum[j-pitch]+g; blueSum[j] = blueSum[j-pitch]+b
            }
        }
        func mean(_ table: [Double],_ x: Int,_ y: Int) -> Double {
            let x0 = max(0,x-24), x1 = min(w,x+25), y0 = max(0,y-24), y1 = min(h,y+25)
            return (table[y1*pitch+x1]-table[y0*pitch+x1]-table[y1*pitch+x0]+table[y0*pitch+x0])/Double((x1-x0)*(y1-y0))
        }
        func isBlue(_ r:Double,_ g:Double,_ b:Double) -> Bool {
            let high = max(r,g,b), low = min(r,g,b), delta = high-low
            guard high > 0.10, delta > 0.08, delta/max(0.001,high) > 0.25, b-r > 0.07 else { return false }
            var hue: Double
            if high == b { hue = 60*(4+(r-g)/delta) }
            else if high == g { hue = 60*(2+(b-r)/delta) }
            else { hue = 60*((g-b)/delta); if hue < 0 { hue += 360 } }
            return (185...265).contains(hue)
        }
        var blue = [UInt8](repeating:0,count:w*h), marker = [UInt8](repeating:0,count:w*h), strong = [UInt8](repeating:0,count:w*h)
        var count = 0
        for y in 0..<h { for x in 0..<w {
            let i = y*rowBytes+x*4
            let b = Double(bytes[i])/255, g = Double(bytes[i+1])/255, r = Double(bytes[i+2])/255
            let high = max(r,g,b), low = min(r,g,b)
            let cr = r/max(0.08,mean(redSum,x,y)), cg = g/max(0.08,mean(greenSum,x,y)), cb = b/max(0.08,mean(blueSum,x,y))
            let corrected = b > 0.08 && b > r*0.7 && high-low >= 0.025 && (high-low)/max(0.001,high) >= 0.08 && cr < 0.95 && isBlue(cr,cg,cb)
            let rawBlue = isBlue(r,g,b)
            if rawBlue || corrected { blue[y*w+x] = 1 }
            if rawBlue || (corrected && b > r*1.05 && (high-low)/max(0.001,high) >= 0.20) { strong[y*w+x] = 1 }
            let pink = r > 0.30 && r > g*1.10 && cr > cg*1.20 && cb > cg*1.10
            let orange = r > 0.35 && r > g*1.15 && cr > cg*1.30 && cg > cb*1.05
            if pink || orange { marker[y*w+x] = 1 }
        } }
        blue = supportedBorderColor(weak:blue,strong:strong,w:w,h:h)
        count = blue.reduce(0) { $0+Int($1) }
        onDiagnostics?("Supported border pixels: \(count) / \(w*h)")
        guard Double(count)/Double(w*h) >= 0.002, Double(count)/Double(w*h) < 0.35 else { throw TapeError.noTape }
        // Cone ground-contact evidence complements visible border pixels; do not turn
        // furniture, cone tops or arbitrary room colors into a course outline.
        let repairedMarkers = morphology(marker,w:w,h:h,radius:3,dilate:true)
        let assisted = markerBaseSupport(blue:blue,markers:repairedMarkers,w:w,h:h)
        onDiagnostics?("Supported marker components: \(assisted.count)")
        let boundaryEvidence = assisted.mask
        if let onMask {
            for (pixels,label) in [(blue,0),(repairedMarkers,-1),(boundaryEvidence,-2)] {
                var diagnostic:CVPixelBuffer?
                if CVPixelBufferCreate(kCFAllocatorDefault,w,h,kCVPixelFormatType_OneComponent8,nil,&diagnostic) == kCVReturnSuccess,let diagnostic {
                    CVPixelBufferLockBaseAddress(diagnostic,[])
                    let p = CVPixelBufferGetBaseAddress(diagnostic)!.assumingMemoryBound(to:UInt8.self),stride = CVPixelBufferGetBytesPerRow(diagnostic)
                    for y in 0..<h { for x in 0..<w { p[y*stride+x] = pixels[y*w+x] == 0 ? 0 : 255 } }
                    CVPixelBufferUnlockBaseAddress(diagnostic,[]);onMask(diagnostic,label)
                }
            }
        }
        // Repair only short gaps. Never bridge large occlusions or invent a full course.
        var best: (proposal:TapeProposal, area:Double)?
        for radius in [1,2,3,4,6,8] {
            let closed = morphology(boundaryEvidence,w:w,h:h,radius:radius,dilate:true)
            var mask: CVPixelBuffer?
            guard CVPixelBufferCreate(kCFAllocatorDefault,w,h,kCVPixelFormatType_OneComponent8,nil,&mask) == kCVReturnSuccess, let mask else { throw TapeError.image }
            CVPixelBufferLockBaseAddress(mask,[])
            let maskBytes = CVPixelBufferGetBaseAddress(mask)!.assumingMemoryBound(to:UInt8.self), maskStride = CVPixelBufferGetBytesPerRow(mask)
            for y in 0..<h { for x in 0..<w { maskBytes[y*maskStride+x] = closed[y*w+x] == 0 ? 0 : 255 } }
            CVPixelBufferUnlockBaseAddress(mask,[])
            onMask?(mask,radius)
            let request = VNDetectContoursRequest()
            request.detectsDarkOnLight = false; request.contrastAdjustment = 1; request.maximumImageDimension = 640
            try VNImageRequestHandler(cvPixelBuffer:mask,orientation:.up).perform([request])
            guard let observation = request.results?.first else { continue }
            var contours: [(polygon:TrackPolygon, area:Double, holeArea:Double, isHole:Bool)] = []
            func area(_ points: [TrackPoint]) -> Double {
                guard points.count >= 3 else { return 0 }
                return abs(points.indices.reduce(0.0) { s,i in let a = points[i], b = points[(i+1)%points.count]; return s+a.x*b.y-b.x*a.y })/2
            }
            func rawPoints(_ contour: VNContour) -> [TrackPoint] { contour.normalizedPoints.map { TrackPoint(x:Double($0.x),y:1-Double($0.y)) } }
            func visit(_ contour: VNContour, depth:Int) {
                let a = area(rawPoints(contour))
                if a >= 0.05 { onDiagnostics?("Raw contour depth \(depth), area \(a), children \(contour.childContourCount), points \(contour.pointCount)") }
                if a >= 0.005 {
                    for epsilon in [0.002,0.003,0.0045,0.006,0.009,0.013,0.02] {
                        if let simplified = try? contour.polygonApproximation(epsilon:Float(epsilon)) {
                            var points = rawPoints(simplified)
                            if let first = points.first, let last = points.last, hypot(first.x-last.x,first.y-last.y)<0.003 { points.removeLast() }
                            var filtered: [TrackPoint] = []
                            for point in points where filtered.last.map({ hypot($0.x-point.x,$0.y-point.y)>=0.003 }) ?? true { filtered.append(point) }
                            let polygon = pruneSpurs(TrackPolygon(points:filtered))
                            if polygon.isValid {
                                contours.append((polygon,area(polygon.points),contour.childContours.reduce(0.0) { $0+area(rawPoints($1)) },depth%2 == 1)); break
                            }
                        }
                    }
                }
                contour.childContours.forEach { visit($0,depth:depth+1) }
            }
            observation.topLevelContours.forEach { visit($0,depth:0) }
            // A tape outline encloses mostly non-blue floor. Solid blue furniture is not an outline.
            onDiagnostics?("Radius \(radius): \(contours.count) valid polygons; largest \(contours.sorted { $0.area > $1.area }.prefix(4).map { String(format:"%.3f/%.3f",$0.area,$0.holeArea) }.joined(separator:", "))")
            let rings = contours.filter { candidate in
                guard candidate.area >= 0.05 && candidate.area <= 0.94 else { return false }
                let enclosedFraction = candidate.holeArea/candidate.area
                if enclosedFraction >= 0.55 { return true }
                guard enclosedFraction >= 0.35, let region = DetectionRegion(outer:candidate.polygon) else { return false }
                // Dilation thickens the near border much more than the far one. Test the
                // enclosed free area against original pixels instead of the grown band.
                let interior = region.mask(width:w,height:h)
                var floor = 0,total = 0
                for y in stride(from:0,to:h,by:2) { for x in stride(from:0,to:w,by:2) where interior[y*w+x] != 0 {
                    total += 1;if boundaryEvidence[y*w+x] == 0 { floor += 1 }
                } }
                return total > 0 && Double(floor)/Double(total) >= 0.65
            }.sorted { $0.area > $1.area }
            guard let outer = rings.first else { continue }
            var supported = 0, sampled = 0
            for y in stride(from:0,to:h,by:2) { for x in stride(from:0,to:w,by:2) where blue[y*w+x] != 0 {
                sampled += 1
                let point = TrackPoint(x:Double(x)/Double(w),y:Double(y)/Double(h))
                if outer.polygon.contains(point) || outer.polygon.edgeDistance(point)<0.008 { supported += 1 }
            } }
            guard Double(supported)/Double(max(1,sampled)) >= 0.65 else { continue }
            // The drivable lane can itself be a large C-shaped hole because start tape
            // joins the two borders. It must not be mistaken for the central infield.
            let center = areaCenter(outer.polygon)
            let inner = contours.filter { candidate in
                guard candidate.area >= 0.008, candidate.area < outer.area*0.80,
                      candidate.isHole || candidate.holeArea/candidate.area > 0.55,
                      candidate.polygon.contains(center),
                      candidate.polygon.points.allSatisfy({ outer.polygon.contains($0) }) else { return false }
                var near = 0.0, perimeter = 0.0
                let band = max(0.02,Double(radius*2+6)/Double(min(w,h)))
                for i in candidate.polygon.points.indices {
                    let a = candidate.polygon.points[i], b = candidate.polygon.points[(i+1)%candidate.polygon.points.count]
                    let length = hypot(a.x-b.x,a.y-b.y)
                    for sample in 0..<5 {
                        let t = (Double(sample)+0.5)/5
                        let p = TrackPoint(x:a.x+(b.x-a.x)*t,y:a.y+(b.y-a.y)*t)
                        if outer.polygon.edgeDistance(p) < band { near += length/5 }
                    }
                    perimeter += length
                }
                return near/max(0.0001,perimeter) < 0.35
            }.max { $0.area < $1.area }
            var proposal = TapeProposal(outer:outer.polygon,infield:inner?.polygon,timestamp:timestamp,frameWidth:sourceWidth,frameHeight:sourceHeight,repairedGapPixels:radius*2)
            proposal.markerComponents = assisted.count
            if best == nil || outer.area > best!.area*1.15 || (outer.area >= best!.area*0.97 && best!.proposal.infield == nil && proposal.infield != nil) { best = (proposal,outer.area) }
        }
        if let best {
            var proposal = best.proposal
            if let infield = proposal.infield { proposal.startFinish = CrossTrackTapeDetector(onDiagnostics:onDiagnostics).detect(blue:blue,width:w,height:h,outer:proposal.outer,infield:infield) }
            onDiagnostics?("Cross-strip: \(String(describing:proposal.startFinish))")
            return proposal
        }
        throw TapeError.openOutline
    }
    /// Hysteresis color segmentation: retain faded border pixels only when connected
    /// to strong border color. A neutral wall must not become a blue boundary merely
    /// because its local lighting differs from the floor.
    private func supportedBorderColor(weak:[UInt8],strong:[UInt8],w:Int,h:Int) -> [UInt8] {
        var joined = morphology(weak,w:w,h:h,radius:3,dilate:true)
        var result = [UInt8](repeating:0,count:w*h),stack:[Int] = []
        for start in joined.indices where joined[start] != 0 {
            joined[start] = 0;stack.removeAll(keepingCapacity:true);stack.append(start)
            var cursor = 0,seeds = 0
            while cursor < stack.count {
                let i = stack[cursor];cursor += 1;let x = i%w,y = i/w
                if strong[i] != 0 { seeds += 1 }
                for dy in -1...1 { for dx in -1...1 where x+dx >= 0 && x+dx < w && y+dy >= 0 && y+dy < h {
                    let next = (y+dy)*w+x+dx
                    if joined[next] != 0 { joined[next] = 0;stack.append(next) }
                } }
            }
            if seeds >= 3 { for i in stack where weak[i] != 0 { result[i] = 1 } }
        }
        return result
    }
    /// Add only observed marker bases supported by nearby border evidence. Long chains
    /// need separated border anchors; unsupported spaces still remain empty.
    private func markerBaseSupport(blue:[UInt8],markers:[UInt8],w:Int,h:Int) -> (mask:[UInt8],count:Int) {
        var remaining = markers, combined = blue, stack:[Int] = [], accepted = 0
        func nearBorder(_ x:Int,_ y:Int) -> Bool {
            for dy in -6...6 { for dx in -6...6 where x+dx >= 0 && x+dx < w && y+dy >= 0 && y+dy < h {
                if blue[(y+dy)*w+x+dx] != 0 { return true }
            } }
            return false
        }
        for start in remaining.indices where remaining[start] != 0 {
            remaining[start] = 0;stack.removeAll(keepingCapacity:true);stack.append(start)
            var cursor = 0,minX = w,maxX = 0,minY = h,maxY = 0
            while cursor < stack.count {
                let index = stack[cursor];cursor += 1;let x = index%w,y = index/w
                minX = min(minX,x);maxX = max(maxX,x);minY = min(minY,y);maxY = max(maxY,y)
                for dy in -1...1 { for dx in -1...1 where x+dx >= 0 && x+dx < w && y+dy >= 0 && y+dy < h {
                    let next = (y+dy)*w+x+dx
                    if remaining[next] != 0 { remaining[next] = 0;stack.append(next) }
                } }
            }
            let width = maxX-minX+1,height = maxY-minY+1
            guard stack.count >= 2,stack.count <= w*h/60,width >= 1,height >= 1,
                  width <= max(30,w*35/100),height <= max(36,h*18/100) else { continue }
            var bases = [Int](repeating:-1,count:width)
            for index in stack { bases[index%w-minX] = max(bases[index%w-minX],index/w) }
            let anchors = bases.indices.filter { bases[$0] >= 0 && nearBorder(minX+$0,bases[$0]) }
            guard anchors.count >= min(2,width) else { continue }
            let supportedChain = width <= 30 || anchors.last!-anchors.first! >= width*2/5
            var added = 0
            for column in bases.indices where bases[column] >= 0 && (supportedChain || anchors.contains(column)) {
                let x = minX+column,y = bases[column]
                for dy in -1...0 where y+dy >= 0 { let i = (y+dy)*w+x;if combined[i] == 0 { combined[i] = 1;added += 1 } }
            }
            if added > 0 { accepted += 1 }
        }
        return (combined,accepted)
    }
    /// Remove small outward branches attached through a narrow neck (e.g. a blue basket
    /// touching the tape). Never fill a large concavity or replace the course with a hull.
    private func pruneSpurs(_ original: TrackPolygon) -> TrackPolygon {
        func area(_ ps:[TrackPoint]) -> Double {
            abs(ps.indices.reduce(0.0) { s,i in let a=ps[i], b=ps[(i+1)%ps.count]; return s+a.x*b.y-b.x*a.y })/2
        }
        var polygon = original
        for _ in 0..<8 {
            let ps = polygon.points, n = ps.count
            guard n > 4 else { break }
            let before = area(ps)
            var replacement: TrackPolygon?
            search: for i in 0..<n { for steps in 2..<(n-1) {
                let j = (i+steps)%n, distance = hypot(ps[i].x-ps[j].x,ps[i].y-ps[j].y)
                guard distance <= 0.07 else { continue }
                var length = 0.0
                for k in 0..<steps { let a=ps[(i+k)%n],b=ps[(i+k+1)%n]; length += hypot(a.x-b.x,a.y-b.y) }
                guard length >= distance*3, length <= 0.45 else { continue }
                var kept = [ps[i],ps[j]]
                for k in (steps+1)..<n { kept.append(ps[(i+k)%n]) }
                let candidate = TrackPolygon(points:kept), removed = before-area(kept)
                if candidate.isValid && removed > 0 && removed < min(0.008,before*0.025) { replacement = candidate; break search }
            } }
            guard let replacement else { break }; polygon = replacement
        }
        return polygon
    }
    private func areaCenter(_ polygon: TrackPolygon) -> TrackPoint {
        var area = 0.0, x = 0.0, y = 0.0
        for i in polygon.points.indices {
            let a = polygon.points[i], b = polygon.points[(i+1)%polygon.points.count], cross = a.x*b.y-b.x*a.y
            area += cross; x += (a.x+b.x)*cross; y += (a.y+b.y)*cross
        }
        return TrackPoint(x:x/(3*area),y:y/(3*area))
    }
    /// Separable square dilation/erosion; bounded scratch storage, independent of capture resolution.
    private func morphology(_ pixels:[UInt8],w:Int,h:Int,radius:Int,dilate:Bool) -> [UInt8] {
        var horizontal = [UInt8](repeating:0,count:w*h), result = horizontal
        for y in 0..<h { for x in 0..<w {
            var value: UInt8 = dilate ? 0 : 1
            for dx in -radius...radius {
                let other: UInt8 = x+dx >= 0 && x+dx < w ? pixels[y*w+x+dx] : 0
                value = dilate ? max(value,other) : min(value,other)
            }
            horizontal[y*w+x] = value
        } }
        for y in 0..<h { for x in 0..<w {
            var value: UInt8 = dilate ? 0 : 1
            for dy in -radius...radius {
                let other: UInt8 = y+dy >= 0 && y+dy < h ? horizontal[(y+dy)*w+x] : 0
                value = dilate ? max(value,other) : min(value,other)
            }
            result[y*w+x] = value
        } }
        return result
    }
    public enum TapeError: LocalizedError {
        case image, noTape, openOutline
        public var errorDescription: String? {
            switch self {
            case .image: return "Camera image could not be read. Try again."
            case .noTape: return "Not enough visible track-border evidence. Show the course and its border/cone markers in steady light."
            case .openOutline: return "Could not reliably close the track boundary. Review visible borders and cone markers, or complete the outline manually."
            }
        }
    }
}

/// Track-layout detection combines visible border color, cone bases and enclosed-lane topology.
/// Keep the old type available for replay/log compatibility.
public typealias TrackLayoutDetector = BlueTapeDetector
