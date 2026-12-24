import Foundation

/// Simple polygon in normalized, top-left camera coordinates. Concave outlines are supported.
public struct TrackPolygon: Codable, Equatable {
    public var points: [TrackPoint]
    public init(points: [TrackPoint]) { self.points = points }
    private func cross(_ a: TrackPoint, _ b: TrackPoint, _ c: TrackPoint) -> Double {
        (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x)
    }
    public var isValid: Bool {
        guard (3...32).contains(points.count), points.allSatisfy(\.isValid) else { return false }
        var area = 0.0
        for i in points.indices {
            let a = points[i], b = points[(i+1)%points.count]
            guard hypot(a.x-b.x,a.y-b.y) >= 0.003 else { return false }
            area += a.x*b.y-b.x*a.y
            for j in points.indices where j > i+1 && !(i == 0 && j == points.count-1) {
                let c = points[j], d = points[(j+1)%points.count]
                let abC = cross(a,b,c), abD = cross(a,b,d), cdA = cross(c,d,a), cdB = cross(c,d,b)
                // Reject crossing or overlapping nonadjacent edges, including touching vertices.
                if max(min(a.x,b.x),min(c.x,d.x)) <= min(max(a.x,b.x),max(c.x,d.x))+1e-10 &&
                   max(min(a.y,b.y),min(c.y,d.y)) <= min(max(a.y,b.y),max(c.y,d.y))+1e-10 &&
                   abC*abD <= 1e-14 && cdA*cdB <= 1e-14 { return false }
            }
        }
        return abs(area)/2 >= 0.0005
    }
    public func edgeDistance(_ p: TrackPoint) -> Double {
        guard points.count >= 3 else { return .infinity }
        return points.indices.map { i in
            let a = points[i], b = points[(i+1)%points.count]
            let dx = b.x-a.x, dy = b.y-a.y
            let t = max(0,min(1,((p.x-a.x)*dx+(p.y-a.y)*dy)/max(1e-12,dx*dx+dy*dy)))
            return hypot(p.x-a.x-t*dx,p.y-a.y-t*dy)
        }.min() ?? .infinity
    }
    public func contains(_ p: TrackPoint) -> Bool {
        guard points.count >= 3 else { return false }
        if edgeDistance(p) < 1e-10 { return true }
        var inside = false
        for i in points.indices {
            let a = points[i], b = points[(i+1)%points.count]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x-a.x)*(p.y-a.y)/(b.y-a.y)+a.x { inside.toggle() }
        }
        return inside
    }
}

public struct BoundaryIncident: Codable, Equatable {
    public let number: Int
    /// First confidently outside observation, confirmed after a short dwell. Not a tape-crossing estimate.
    public let timestamp: Double
    public let point: TrackPoint
    public let phase: String
    public let lapNumber: Int?
    public let reason: String
}

public struct BoundarySnapshot: Codable {
    public let outer: TrackPolygon?
    public let exclusions: [TrackPolygon]
    public let buzzerEnabled: Bool
    public let isOutside: Bool?
    public let totalIncidents: Int
    public let recentIncidents: [BoundaryIncident]
}

/// One alert per observed excursion. No extrapolation through lost tracking and no lap penalties.
public struct TrackBoundaryMonitor {
    private var outer: TrackPolygon?
    private var exclusions: [TrackPolygon] = []
    public var buzzerEnabled = true
    private var outside: Bool?
    private var activeExcursion = false
    private var candidate: (outside: Bool, start: Double, point: TrackPoint, phase: String, lap: Int?)?
    private var previousTime: Double?
    private var total = 0
    private var recent: [BoundaryIncident] = []
    public init() {}
    public var snapshot: BoundarySnapshot { BoundarySnapshot(outer:outer,exclusions:exclusions,buzzerEnabled:buzzerEnabled,isOutside:outside,totalIncidents:total,recentIncidents:recent) }
    public mutating func setOuter(_ polygon: TrackPolygon) {
        guard polygon.isValid else { return }; outer = polygon; activeExcursion = false; breakContinuity()
    }
    public mutating func setExclusion(_ polygon: TrackPolygon) {
        guard polygon.isValid else { return }
        // One editable infield region; use a concave outer perimeter for other course shapes.
        exclusions = [polygon]; breakContinuity()
    }
    public mutating func clearExclusions() { exclusions.removeAll(); breakContinuity() }
    public mutating func clearGeometry() { outer = nil; exclusions.removeAll(); reset() }
    public mutating func reset() { total = 0; recent.removeAll(); activeExcursion = false; breakContinuity() }
    public mutating func assignNextLap(since timestamp:Double,number:Int) {
        for i in recent.indices where recent[i].phase == "timed" && recent[i].timestamp >= timestamp {
            let incident = recent[i]
            recent[i] = BoundaryIncident(number:incident.number,timestamp:incident.timestamp,point:incident.point,phase:incident.phase,lapNumber:number,reason:incident.reason)
        }
    }
    public mutating func assignLap(_ incident:BoundaryIncident,number:Int) -> BoundaryIncident {
        let updated = BoundaryIncident(number:incident.number,timestamp:incident.timestamp,point:incident.point,phase:"timed",lapNumber:number,reason:incident.reason)
        if recent.last?.number == incident.number { recent[recent.count-1] = updated }
        return updated
    }
    public mutating func restoreResults(_ results:LapResults) {
        guard results.isValid, let total = results.totalBoundaryIncidents, let recent = results.recentBoundaryIncidents else { return }
        reset(); self.total = total; self.recent = recent
    }
    public mutating func breakContinuity() { candidate = nil; previousTime = nil; outside = nil }
    public mutating func observe(_ point: TrackPoint?, timestamp: Double, phase: String, lapNumber: Int?, box:TrackBox? = nil) -> BoundaryIncident? {
        guard let outer, let point, point.isValid, timestamp.isFinite else { breakContinuity(); return nil }
        if let previousTime, timestamp <= previousTime { return nil }
        if let previousTime, timestamp-previousTime > 0.3 { candidate = nil; outside = nil }
        previousTime = timestamp
        let polygons = [outer]+exclusions
        // Ignore a narrow uncertainty band rather than buzzing on box jitter at the tape.
        let uncertainty = box.map { max(0.003,min(0.012,min($0.width,$0.height)*0.25)) } ?? 0.003
        guard !polygons.contains(where: { $0.edgeDistance(point) < uncertainty }) else { candidate = nil; return nil }
        let isOutside = !outer.contains(point) || exclusions.contains { $0.contains(point) }
        outside = isOutside
        if candidate?.outside != isOutside { candidate = (isOutside,timestamp,point,phase,lapNumber) }
        guard let candidate, timestamp-candidate.start >= (isOutside ? 0.12 : 0.25) else { return nil }
        if !isOutside { activeExcursion = false; return nil }
        guard !activeExcursion else { return nil }
        activeExcursion = true; total += 1
        let incident = BoundaryIncident(number:total,timestamp:candidate.start,point:candidate.point,phase:candidate.phase,lapNumber:candidate.lap,reason:"observedOutside")
        recent.append(incident)
        if recent.count > 50 { recent.removeFirst(recent.count-50) }
        return incident
    }
}
