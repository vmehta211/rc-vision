import Foundation
import CoreVideo

/// Low-resolution luma samples with top-left origin. The detector never retains camera buffers.
public struct DetectionImage {
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]
    public init(width: Int, height: Int, pixels: [UInt8]) { self.width = width; self.height = height; self.pixels = pixels }
    public init?(pixelBuffer: CVPixelBuffer, maxEdge: Int = 640) {
        let sourceWidth = CVPixelBufferGetWidth(pixelBuffer), sourceHeight = CVPixelBufferGetHeight(pixelBuffer)
        let scale = min(1, Double(max(16,min(640,maxEdge))) / Double(max(sourceWidth, sourceHeight)))
        width = max(1, Int(Double(sourceWidth) * scale)); height = max(1, Int(Double(sourceHeight) * scale))
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        var values = [UInt8](repeating: 0, count: width * height)
        if CVPixelBufferIsPlanar(pixelBuffer), CVPixelBufferGetPlaneCount(pixelBuffer) >= 2,
           let base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) {
            let data = base.assumingMemoryBound(to: UInt8.self), stride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
            for y in 0..<height {
                let row = min(sourceHeight - 1, y * sourceHeight / height) * stride
                for x in 0..<width { values[y * width + x] = data[row + min(sourceWidth - 1, x * sourceWidth / width)] }
            }
        } else if CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA, let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
            let data = base.assumingMemoryBound(to: UInt8.self), stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
            for y in 0..<height {
                let row = min(sourceHeight - 1, y * sourceHeight / height) * stride
                for x in 0..<width {
                    let index = row + min(sourceWidth - 1, x * sourceWidth / width) * 4
                    let blue = Int(data[index]), green = Int(data[index+1]), red = Int(data[index+2])
                    let luma = 29 * blue + 150 * green + 77 * red
                    values[y * width + x] = UInt8(luma / 256)
                }
            }
        } else { return nil }
        pixels = values
    }
}

public struct MotionCandidate {
    public let box: TrackBox
    public let score: Double
    public let darkness: Double
}

/// Fixed-camera, single moving vehicle proposal generator. This is motion/contrast detection,
/// not a trained car classifier. Parked objects are excluded by temporal differencing.
public final class MotionCarDetector {
    private var previous: DetectionImage?
    private var previousTime: Double?
    private var region: DetectionRegion?
    private var regionMask: [UInt8]?
    private var regionSize: (Int,Int)?
    public func setRegion(_ region:DetectionRegion?) {
        guard self.region != region else { return }
        self.region = region; regionMask = nil; regionSize = nil; reset()
    }
    public private(set) var cameraMoving = false
    public init() {}
    public func reset() { previous = nil; previousTime = nil; cameraMoving = false }
    public func detect(_ image: DetectionImage, timestamp: Double, recoveryWindow:TrackBox? = nil) -> [MotionCandidate] {
        let w = image.width, h = image.height
        guard w >= 16, h >= 16, image.pixels.count == w*h, timestamp.isFinite else { return [] }
        if regionSize == nil || regionSize! != (w,h) { regionMask = region?.mask(width:w,height:h); regionSize = (w,h) }
        let allowed = regionMask
        let recovery = recoveryWindow.map { (Int($0.x*Double(w)),Int($0.y*Double(h)),Int(($0.x+$0.width)*Double(w)),Int(($0.y+$0.height)*Double(h))) }
        func usable(_ x:Int,_ y:Int) -> Bool {
            if allowed == nil || allowed![y*w+x] != 0 { return true }
            return recovery.map { x >= $0.0 && y >= $0.1 && x <= $0.2 && y <= $0.3 } ?? false
        }
        if let previousTime, timestamp <= previousTime { return [] }
        defer { previous = image; previousTime = timestamp }
        guard let old = previous, old.width == w, old.height == h,
              let previousTime, timestamp > previousTime, timestamp - previousTime <= 0.35 else { cameraMoving = false; return [] }
        // Estimate small handheld/tripod vibration and global exposure change on sparse background samples.
        var samples: [(Int, Int)] = []
        for tileY in stride(from: 4, to: h-4, by: 8) { for tileX in stride(from: 4, to: w-4, by: 8) {
            var strongest = -1, sx = tileX, sy = tileY
            for y in tileY..<min(tileY+8,h-4) { for x in tileX..<min(tileX+8,w-4) {
                guard usable(x,y), usable(x-1,y), usable(x,y-1) else { continue }
                let i = y*w+x
                let gradient = abs(Int(image.pixels[i])-Int(image.pixels[i-1])) + abs(Int(image.pixels[i])-Int(image.pixels[i-w]))
                if gradient > strongest { strongest = gradient; sx = x; sy = y }
            } }
            if strongest >= 0 { samples.append((sx,sy)) }
            if strongest > 10 { samples.append((sx-1,sy)); samples.append((sx,sy-1)) }
        } }
        var best = Double.infinity, shiftX = 0, shiftY = 0, bias = 0
        for dy in -3...3 { for dx in -3...3 {
            var brightness = 0, count = 0
            for y in stride(from: 8, to: h-8, by: 16) { for x in stride(from: 8, to: w-8, by: 16) {
                guard usable(x,y), usable(x+dx,y+dy) else { continue }
                brightness += max(-25, min(25, Int(image.pixels[y*w+x]) - Int(old.pixels[(y+dy)*w+x+dx]))); count += 1
            } }
            let offset = count > 0 ? brightness / count : 0
            var cost = 0, used = 0
            for (x,y) in samples {
                guard usable(x+dx,y+dy) else { continue }; used += 1
                cost += min(30, abs(Int(image.pixels[y*w+x]) - Int(old.pixels[(y+dy)*w+x+dx]) - offset))
            }
            let score = (used > 0 ? Double(cost)*Double(samples.count)/Double(used) : Double.infinity) + Double(abs(dx)+abs(dy)) * 0.1
            if score < best { best = score; shiftX = dx; shiftY = dy; bias = offset }
        } }
        var mask = [UInt8](repeating: 0, count: w*h), trail = [UInt8](repeating: 0, count: w*h), changes = 0, analyzed = 0
        for y in 4..<h-4 { for x in 4..<w-4 {
            guard usable(x,y), usable(x+shiftX,y+shiftY) else { continue }; analyzed += 1
            let index = y*w+x, current = Int(image.pixels[index])
            let difference = Int(old.pixels[(y+shiftY)*w+x+shiftX]) + bias - current
            if abs(difference) > 22 { changes += 1 }
            if difference > 16 && current < 150 { mask[index] = 1 }
            if difference < -20 && Int(old.pixels[(y+shiftY)*w+x+shiftX]) < 150 { trail[index] = 1 }
        } }
        cameraMoving = Double(changes) / Double(max(1,allowed == nil ? w*h : analyzed)) > 0.08
        guard !cameraMoving else { return [] }
        // Join adjacent moving edges without expanding retained history or keeping full-resolution buffers.
        var joined = mask
        for y in 4..<h-4 { for x in 4..<w-4 where mask[y*w+x] != 0 {
            for dy in -1...1 { for dx in -1...1 { if usable(x+dx,y+dy) { joined[(y+dy)*w+x+dx] = 1 } } }
        } }
        var candidates: [MotionCandidate] = [], stack: [Int] = []
        for start in 0..<joined.count where joined[start] != 0 {
            joined[start] = 0; stack.removeAll(keepingCapacity: true); stack.append(start)
            var cursor = 0, minX = w, minY = h, maxX = 0, maxY = 0, movingPixels = 0, contrast = 0, darkness = 0
            while cursor < stack.count {
                let index = stack[cursor]; cursor += 1
                let x = index % w, y = index / w
                minX = min(minX,x); maxX = max(maxX,x); minY = min(minY,y); maxY = max(maxY,y)
                if mask[index] != 0 {
                    movingPixels += 1; darkness += Int(image.pixels[index])
                    contrast += max(0, Int(old.pixels[(y+shiftY)*w+x+shiftX]) + bias - Int(image.pixels[index]))
                }
                for dy in -1...1 { for dx in -1...1 {
                    let nx = x+dx, ny = y+dy
                    if nx >= 3 && nx < w-3 && ny >= 3 && ny < h-3 {
                        let neighbor = ny*w+nx
                        if joined[neighbor] != 0 { joined[neighbor] = 0; stack.append(neighbor) }
                    }
                } }
            }
            let bw = maxX-minX+1, bh = maxY-minY+1, area = bw*bh
            let aspect = Double(bw)/Double(bh)
            guard movingPixels >= 4, area >= 12, area <= w*h/50, bw <= w/5, bh <= h/5,
                  aspect >= 0.2, aspect <= 5 else { continue }
            // Pair the newly occupied leading edge with nearby vacated pixels. A leading-edge-only
            // seed can describe half a tiny car and move its timing center onto the tape too early.
            let radius = max(8, min(24, max(bw,bh)))
            var bodyMinX = minX, bodyMaxX = maxX, bodyMinY = minY, bodyMaxY = maxY, trailCount = 0
            let meanDarkness = darkness / movingPixels
            for y in max(4,minY-radius)...min(h-5,maxY+radius) { for x in max(4,minX-radius)...min(w-5,maxX+radius) {
                let index = y*w+x
                if trail[index] != 0 && abs(Int(old.pixels[(y+shiftY)*w+x+shiftX])-meanDarkness) < 45 {
                    bodyMinX = min(bodyMinX,x); bodyMaxX = max(bodyMaxX,x)
                    bodyMinY = min(bodyMinY,y); bodyMaxY = max(bodyMaxY,y); trailCount += 1
                }
            } }
            if trailCount < 2 || (bodyMaxX-bodyMinX+1)*(bodyMaxY-bodyMinY+1) > area*8 {
                bodyMinX = minX; bodyMaxX = maxX; bodyMinY = minY; bodyMaxY = maxY
            }
            let padding = max(2, min(bw,bh)/4)
            let x = max(0,bodyMinX-padding), y = max(0,bodyMinY-padding)
            let right = min(w,bodyMaxX+padding+1), bottom = min(h,bodyMaxY+padding+1)
            let box = TrackBox(x: Double(x)/Double(w), y: Double(y)/Double(h), width: Double(right-x)/Double(w), height: Double(bottom-y)/Double(h))
            guard box.isValid, region?.permitsAcquisition(box) != false || recoveryWindow?.containsPoint(box.center) == true else { continue }
            let score = Double(contrast) / Double(movingPixels) * (1 + Double(movingPixels)/Double(area)) / sqrt(Double(area))
            candidates.append(MotionCandidate(box: box, score: score, darkness: Double(darkness)/Double(movingPixels)))
        }
        return candidates.sorted { $0.score > $1.score }.prefix(12).map { $0 }
    }
}
