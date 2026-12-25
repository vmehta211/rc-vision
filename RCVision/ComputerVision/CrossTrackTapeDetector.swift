import Foundation

/// A proposed cross-strip must form a supported straight bridge from outer to infield.
/// Works in image pixels so portrait/landscape aspect ratio does not bias the fit.
struct CrossTrackTapeDetector {
    var onDiagnostics: ((String) -> Void)?
    private struct Pixel { let x: Double; let y: Double }
    private struct Candidate { let line: FinishLine; let support: Double; let votes: Int }
    func detect(blue: [UInt8], width w: Int, height h: Int, outer: TrackPolygon, infield: TrackPolygon) -> FinishLine? {
        guard w >= 16, h >= 16, w <= 640, h <= 640, blue.count == w*h, outer.isValid, infield.isValid else { return nil }
        var points: [Pixel] = []
        for y in 0..<h { for x in 0..<w where blue[y*w+x] != 0 {
            let p = TrackPoint(x:Double(x)/Double(w),y:Double(y)/Double(h))
            // Suppress the borders themselves. Use the original color mask, never repaired tape.
            if outer.contains(p), !infield.contains(p), outer.edgeDistance(p) > 0.012, infield.edgeDistance(p) > 0.012 {
                var sx = 0.0, sy = 0.0, xx = 0.0, yy = 0.0, xy = 0.0, n = 0.0
                for oy in -6...6 { for ox in -6...6 where x+ox >= 0 && x+ox < w && y+oy >= 0 && y+oy < h && blue[(y+oy)*w+x+ox] != 0 {
                    let dx = Double(ox), dy = Double(oy)
                    sx += dx; sy += dy; xx += dx*dx; yy += dy*dy; xy += dx*dy; n += 1
                } }
                guard n >= 8 else { continue }
                xx -= sx*sx/n; yy -= sy*sy/n; xy -= sx*sy/n
                guard hypot(xx-yy,2*xy)/max(0.001,xx+yy) > 0.45 else { continue }
                let heading = 0.5*atan2(2*xy,xx-yy)
                let nearest = closestEdge(Pixel(x:Double(x),y:Double(y)),polygons:[outer,infield],w:w,h:h)
                // Long border ribbons otherwise dominate the Hough peaks. Keep transverse tape,
                // not tape running parallel to its nearby boundary.
                guard nearest.distance > 18 || abs(cos(heading)*nearest.dy-sin(heading)*nearest.dx) > 0.35 else { continue }
                points.append(Pixel(x:Double(x),y:Double(y)))
            }
        } }
        onDiagnostics?("Cross lane blue pixels: \(points.count)")
        guard points.count >= 8 else { return nil }
        if points.count > 4096 { let step = Int(ceil(Double(points.count)/4096)); points = points.enumerated().compactMap { $0.offset%step == 0 ? $0.element : nil } }
        let diagonal = Int(ceil(hypot(Double(w),Double(h)))), bins = diagonal*2+1
        let angles = (0..<180).map { Double($0)*Double.pi/180 }
        let cosine = angles.map(cos), sine = angles.map(sin)
        var accumulator = [Int](repeating:0,count:180*bins)
        for p in points { for angle in 0..<180 {
            let rho = Int((p.x*cosine[angle]+p.y*sine[angle]).rounded())+diagonal
            if (0..<bins).contains(rho) { accumulator[angle*bins+rho] += 1 }
        } }
        var peaks: [(angle:Int,rho:Int,votes:Int)] = []
        for _ in 0..<48 {
            guard let index = accumulator.indices.max(by:{ accumulator[$0]<accumulator[$1] }), accumulator[index] >= 7 else { break }
            let angle = index/bins, rho = index%bins
            peaks.append((angle,rho-diagonal,accumulator[index]))
            for a in max(0,angle-3)...min(179,angle+3) {
                for r in max(0,rho-4)...min(bins-1,rho+4) { accumulator[a*bins+r] = 0 }
            }
        }
        onDiagnostics?("Cross peaks: \(peaks.prefix(12))")
        var candidates: [Candidate] = []
        for peak in peaks {
            let aligned = points.filter { abs($0.x*cosine[peak.angle]+$0.y*sine[peak.angle]-Double(peak.rho)) <= 2.0 }
            // One Hough peak can contain unrelated, collinear marks across the image.
            // Fit observed contiguous runs separately so their mean cannot land in the infield.
            let ordered = aligned.sorted { -$0.x*sine[peak.angle]+$0.y*cosine[peak.angle] < -$1.x*sine[peak.angle]+$1.y*cosine[peak.angle] }
            var groups:[[Pixel]] = []
            for point in ordered {
                if let last = groups.last?.last, abs(-(point.x-last.x)*sine[peak.angle]+(point.y-last.y)*cosine[peak.angle]) <= 8 { groups[groups.count-1].append(point) }
                else { groups.append([point]) }
            }
            for selected in groups.filter({ $0.count >= 8 }).sorted(by:{ $0.count > $1.count }).prefix(4) {
            let mean = Pixel(x:selected.map(\.x).reduce(0,+)/Double(selected.count),y:selected.map(\.y).reduce(0,+)/Double(selected.count))
            var xx = 0.0, yy = 0.0, xy = 0.0
            for p in selected { let x = p.x-mean.x, y = p.y-mean.y; xx += x*x; yy += y*y; xy += x*y }
            let heading = 0.5*atan2(2*xy,xx-yy), dx = cos(heading), dy = sin(heading)
            let origin = TrackPoint(x:mean.x/Double(w),y:mean.y/Double(h))
            let direction = TrackPoint(x:dx/Double(w),y:dy/Double(h))
            let outerHits = intersections(origin,direction,outer), innerHits = intersections(origin,direction,infield)
            var best: Candidate?
            for a in outerHits { for b in innerHits where a*b < 0 {
                let length = abs(b-a)
                guard length >= 12, length <= Double(max(w,h))*0.5 else { continue }
                let start = TrackPoint(x:origin.x+a*direction.x,y:origin.y+a*direction.y)
                let end = TrackPoint(x:origin.x+b*direction.x,y:origin.y+b*direction.y)
                let line = FinishLine(a:start,b:end)
                guard line.isValid, transverseEndpoint(start,dx:dx,dy:dy,polygon:outer,w:w,h:h),
                      transverseEndpoint(end,dx:dx,dy:dy,polygon:infield,w:w,h:h) else { continue }
                var supported = 0, count = 0, gap = 0, longestGap = 0, validLane = 0
                // Exclude endpoint padding from contour repair; require evidence throughout the lane.
                let trim = min(6.0,length*0.15)
                let low = min(a,b)+trim, high = max(a,b)-trim
                guard high-low >= 8 else { continue }
                for t in stride(from:low,through:high,by:1.0) {
                    let p = TrackPoint(x:origin.x+t*direction.x,y:origin.y+t*direction.y)
                    if outer.contains(p) && !infield.contains(p) { validLane += 1 }
                    let x = Int((p.x*Double(w)).rounded()), y = Int((p.y*Double(h)).rounded())
                    var hit = false
                    for oy in -2...2 { for ox in -2...2 where x+ox >= 0 && x+ox < w && y+oy >= 0 && y+oy < h {
                        if blue[(y+oy)*w+x+ox] != 0 { hit = true }
                    } }
                    count += 1
                    if hit { supported += 1; gap = 0 } else { gap += 1; longestGap = max(longestGap,gap) }
                }
                let support = Double(supported)/Double(max(1,count))
                if support > 0.4 { onDiagnostics?(String(format:"Cross fit theta %d votes %d length %.1f support %.2f gap %d lane %.2f",peak.angle,peak.votes,length,support,longestGap,Double(validLane)/Double(max(1,count)))) }
                guard support >= 0.82, longestGap <= 4, Double(validLane)/Double(max(1,count)) >= 0.95 else { continue }
                let candidate = Candidate(line:line,support:support,votes:selected.count)
                if best == nil || candidate.support > best!.support { best = candidate }
            } }
            if let best { candidates.append(best) }
            }
        }
        let sorted = candidates.sorted { a,b in
            if abs(a.support-b.support) > 0.05 { return a.support > b.support }
            return a.votes > b.votes
        }
        onDiagnostics?("Cross candidates: \(sorted.count)")
        guard let winner = sorted.first else { return nil }
        // Different offsets through one strip are equivalent. Two distinct cross-strips are ambiguous.
        for other in sorted.dropFirst() where other.support >= winner.support-0.08 && other.votes >= Int(Double(winner.votes)*0.65) {
            if separation(winner.line,other.line,w:w,h:h) > 8 { return nil }
        }
        return winner.line
    }
    /// Model segments only propose observed straight bridges. Border geometry still
    /// rejects parallel corner continuations, gaps, out-of-lane spans and ambiguity.
    func detect(segments:[MLSDLineDetector.Segment],width w:Int,height h:Int,outer:TrackPolygon,infield:TrackPolygon) -> FinishLine? {
        guard (16...640).contains(w),(16...640).contains(h),outer.isValid,infield.isValid,segments.count<=200 else {return nil}
        var candidates:[(line:FinishLine,score:Double,coverage:Double)]=[]
        for segment in segments where segment.score.isFinite && segment.score>=0.1 {
            guard [segment.a.x,segment.a.y,segment.b.x,segment.b.y].allSatisfy(\.isFinite) else {continue}
            let sx=segment.a.x*Double(w),sy=segment.a.y*Double(h),ex=segment.b.x*Double(w),ey=segment.b.y*Double(h),length=hypot(ex-sx,ey-sy)
            guard length>=12 else {continue}
            let dx=(ex-sx)/length,dy=(ey-sy)/length,origin=TrackPoint(x:(sx+ex)/2/Double(w),y:(sy+ey)/2/Double(h)),direction=TrackPoint(x:dx/Double(w),y:dy/Double(h))
            for a in intersections(origin,direction,outer) {for b in intersections(origin,direction,infield) where a*b<0 {
                let low=min(a,b),high=max(a,b),bridge=high-low
                guard bridge>=12,bridge<=Double(max(w,h))*0.5 else {continue}
                let overlap=max(0,min(high,length/2)-max(low,-length/2)),coverage=overlap/bridge
                guard coverage>=0.8,max(abs(low),abs(high))<=length/2+6 else {continue}
                let start=TrackPoint(x:origin.x+a*direction.x,y:origin.y+a*direction.y),end=TrackPoint(x:origin.x+b*direction.x,y:origin.y+b*direction.y),line=FinishLine(a:start,b:end)
                guard line.isValid,transverseEndpoint(start,dx:dx,dy:dy,polygon:outer,w:w,h:h),transverseEndpoint(end,dx:dx,dy:dy,polygon:infield,w:w,h:h) else {continue}
                let trim=min(6,bridge*0.15),count=max(8,Int(bridge));var valid=0
                for i in 0..<count {
                    let t=low+trim+(high-low-2*trim)*Double(i)/Double(count-1),p=TrackPoint(x:origin.x+t*direction.x,y:origin.y+t*direction.y)
                    if outer.contains(p) && !infield.contains(p) {valid+=1}
                }
                guard Double(valid)/Double(count)>=0.95 else {continue}
                candidates.append((line,segment.score,coverage))
            }}
        }
        candidates.sort {$0.score*$0.coverage>$1.score*$1.coverage}
        onDiagnostics?("M-LSD supported bridge candidates: \(candidates.count)")
        guard let winner=candidates.first else {return nil}
        for other in candidates.dropFirst() where other.score>=winner.score*0.65 {
            if separation(winner.line,other.line,w:w,h:h)>8 {onDiagnostics?("M-LSD cross-strips ambiguous");return nil}
        }
        return winner.line
    }
    /// At a corner the nearest edge alone can look transverse even when the strip
    /// follows the other incident border. Such continuations require manual placement.
    private func transverseEndpoint(_ p:TrackPoint,dx:Double,dy:Double,polygon:TrackPolygon,w:Int,h:Int) -> Bool {
        for i in polygon.points.indices {
            let a=polygon.points[i],b=polygon.points[(i+1)%polygon.points.count]
            let ex=(b.x-a.x)*Double(w),ey=(b.y-a.y)*Double(h),length=hypot(ex,ey)
            guard length>0.001 else {return false}
            let px=(p.x-a.x)*Double(w),py=(p.y-a.y)*Double(h)
            let t=max(0,min(1,(px*ex+py*ey)/(length*length)))
            if hypot(px-t*ex,py-t*ey)<=6,abs(dx*ey-dy*ex)/length<0.35 {return false}
        }
        return true
    }
    private func closestEdge(_ p:Pixel,polygons:[TrackPolygon],w:Int,h:Int) -> (distance:Double,dx:Double,dy:Double) {
        var best = (distance:Double.infinity,dx:0.0,dy:0.0)
        for polygon in polygons { for i in polygon.points.indices {
            let a = polygon.points[i], b = polygon.points[(i+1)%polygon.points.count]
            let ax = a.x*Double(w), ay = a.y*Double(h), dx = (b.x-a.x)*Double(w), dy = (b.y-a.y)*Double(h)
            let length = hypot(dx,dy), t = max(0,min(1,((p.x-ax)*dx+(p.y-ay)*dy)/max(0.001,length*length)))
            let distance = hypot(p.x-ax-t*dx,p.y-ay-t*dy)
            if distance<best.distance { best = (distance,dx/length,dy/length) }
        } }
        return best
    }
    private func intersections(_ p: TrackPoint,_ d: TrackPoint,_ polygon: TrackPolygon) -> [Double] {
        var values: [Double] = []
        for i in polygon.points.indices {
            let a = polygon.points[i], b = polygon.points[(i+1)%polygon.points.count]
            let ex = b.x-a.x, ey = b.y-a.y, denominator = d.x*ey-d.y*ex
            guard abs(denominator) > 1e-10 else { continue }
            let ax = a.x-p.x, ay = a.y-p.y
            let t = (ax*ey-ay*ex)/denominator, u = (ax*d.y-ay*d.x)/denominator
            if (-1e-7...1.0000001).contains(u) { values.append(t) }
        }
        return values
    }
    private func separation(_ a: FinishLine,_ b: FinishLine,w:Int,h:Int) -> Double {
        func distance(_ p:TrackPoint,_ q:TrackPoint) -> Double { hypot((p.x-q.x)*Double(w),(p.y-q.y)*Double(h)) }
        return min(max(distance(a.a,b.a),distance(a.b,b.b)),max(distance(a.a,b.b),distance(a.b,b.a)))
    }
}
