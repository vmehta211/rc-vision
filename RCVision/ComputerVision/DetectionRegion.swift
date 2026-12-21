import Foundation

/// Acquisition is limited to the driving surface. Established tracks may leave it for bounds alerts.
public struct DetectionRegion: Equatable {
    public let outer: TrackPolygon
    public let exclusions: [TrackPolygon]
    public init?(outer: TrackPolygon?, exclusions: [TrackPolygon] = []) {
        guard let outer, outer.isValid, exclusions.allSatisfy(\.isValid) else { return nil }
        self.outer = outer; self.exclusions = exclusions
    }
    public func contains(_ point: TrackPoint) -> Bool {
        outer.contains(point) && !exclusions.contains { $0.contains(point) }
    }
    public func permitsAcquisition(_ box: TrackBox) -> Bool {
        guard contains(box.center) else { return false }
        var inside = 0
        for y in [0.1,0.5,0.9] { for x in [0.1,0.5,0.9] {
            if contains(TrackPoint(x:box.x+x*box.width,y:box.y+y*box.height)) { inside += 1 }
        } }
        return inside >= 7
    }
    /// Only a recently established car can briefly search across a nearby boundary.
    public func recoveryWindow(for box:TrackBox, lastSeen:Double, at timestamp:Double) -> TrackBox? {
        guard box.isValid, timestamp.isFinite, lastSeen.isFinite, (0...2).contains(timestamp-lastSeen) else { return nil }
        let radius = min(0.12,max(0.05,max(box.width,box.height)*2))
        guard ([outer]+exclusions).contains(where:{ $0.edgeDistance(box.center) <= radius }) else { return nil }
        let x = max(0,box.center.x-radius), y = max(0,box.center.y-radius)
        return TrackBox(x:x,y:y,width:min(1,box.center.x+radius)-x,height:min(1,box.center.y+radius)-y)
    }
    /// Scanline fill once per geometry/image-size change, not per candidate or frame.
    public func mask(width: Int, height: Int) -> [UInt8] {
        guard width > 0, height > 0 else { return [] }
        var pixels = [UInt8](repeating:0,count:width*height)
        func fill(_ polygon:TrackPolygon,_ value:UInt8) {
            for row in 0..<height {
                let y = (Double(row)+0.5)/Double(height)
                var intersections:[Double] = []
                for i in polygon.points.indices {
                    let a = polygon.points[i], b = polygon.points[(i+1)%polygon.points.count]
                    if (a.y>y) != (b.y>y) { intersections.append(a.x+(y-a.y)*(b.x-a.x)/(b.y-a.y)) }
                }
                intersections.sort()
                for i in stride(from:0,to:intersections.count-1,by:2) {
                    let left = max(0,Int(ceil(intersections[i]*Double(width)-0.5)))
                    let right = min(width-1,Int(floor(intersections[i+1]*Double(width)-0.5)))
                    if left <= right { for column in left...right { pixels[row*width+column] = value } }
                }
            }
        }
        fill(outer,1); exclusions.forEach { fill($0,0) }
        return pixels
    }
}

extension TrackBox {
    func containsPoint(_ point:TrackPoint) -> Bool {
        point.x >= x && point.x <= x+width && point.y >= y && point.y <= y+height
    }
}
