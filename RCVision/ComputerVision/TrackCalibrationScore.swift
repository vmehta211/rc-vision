import Foundation

/// Offline calibration evaluation. No reference geometry is used by the detector.
public struct TrackCalibrationScore: Codable {
    public let detected:Bool
    public let falsePositive:Bool
    public let drivableIoU:Double?
    public let boundaryMeanPixels:Double?
    public let falseInfieldExclusion:Double?
    public let gateExpected:Bool
    public let gateDetected:Bool
    public let gateEndpointPixels:Double?
    public let gateAngleDegrees:Double?

    public static func evaluate(reference:CourseConfiguration?,prediction:CourseConfiguration?,ignored:[TrackPolygon] = [],width:Int = 640,height:Int = 360) -> TrackCalibrationScore {
        precondition((16...640).contains(width) && (16...640).contains(height))
        let prediction = prediction.flatMap { $0.isValid && $0.outer != nil ? $0 : nil }
        guard let reference,let outer = reference.outer,reference.isValid else {
            return Self(detected:prediction != nil,falsePositive:prediction != nil,drivableIoU:nil,boundaryMeanPixels:nil,falseInfieldExclusion:nil,gateExpected:false,gateDetected:prediction?.startFinish != nil,gateEndpointPixels:nil,gateAngleDegrees:nil)
        }
        let truthMask = DetectionRegion(outer:outer,exclusions:[reference.infield].compactMap{$0})!.mask(width:width,height:height)
        let predictedMask = prediction.flatMap { DetectionRegion(outer:$0.outer,exclusions:[$0.infield].compactMap{$0}) }?.mask(width:width,height:height) ?? [UInt8](repeating:0,count:width*height)
        let infieldMask = prediction?.infield.flatMap { DetectionRegion(outer:$0) }?.mask(width:width,height:height) ?? [UInt8](repeating:0,count:width*height)
        var ignoredMask = [UInt8](repeating:0,count:width*height)
        for polygon in ignored where polygon.isValid {
            let mask = DetectionRegion(outer:polygon)!.mask(width:width,height:height)
            for i in mask.indices where mask[i] != 0 { ignoredMask[i] = 1 }
        }
        var intersection = 0,union = 0,truthArea = 0,excluded = 0
        for i in truthMask.indices where ignoredMask[i] == 0 {
            let a = truthMask[i] != 0,b = predictedMask[i] != 0
            if a { truthArea += 1;if infieldMask[i] != 0 { excluded += 1 } }
            if a && b { intersection += 1 };if a || b { union += 1 }
        }
        func distance(_ p:TrackPoint,_ polygon:TrackPolygon) -> Double {
            polygon.points.indices.map { i in
                let a = polygon.points[i],b = polygon.points[(i+1)%polygon.points.count]
                let dx = (b.x-a.x)*Double(width),dy = (b.y-a.y)*Double(height)
                let px = (p.x-a.x)*Double(width),py = (p.y-a.y)*Double(height)
                let t = max(0,min(1,(px*dx+py*dy)/max(1e-12,dx*dx+dy*dy)))
                return hypot(px-t*dx,py-t*dy)
            }.min() ?? hypot(Double(width),Double(height))
        }
        func directed(_ a:TrackPolygon,_ b:TrackPolygon?) -> [Double] {
            var errors:[Double] = []
            for i in a.points.indices {
                let p = a.points[i],q = a.points[(i+1)%a.points.count]
                let steps = max(1,Int(ceil(hypot((q.x-p.x)*Double(width),(q.y-p.y)*Double(height))/4)))
                for j in 0..<steps {
                    let t = (Double(j)+0.5)/Double(steps),r = TrackPoint(x:p.x+(q.x-p.x)*t,y:p.y+(q.y-p.y)*t)
                    let x = min(width-1,max(0,Int(r.x*Double(width)))),y = min(height-1,max(0,Int(r.y*Double(height))))
                    if ignoredMask[y*width+x] == 0 { errors.append(b.map{distance(r,$0)} ?? hypot(Double(width),Double(height))) }
                }
            }
            return errors
        }
        var errors = directed(outer,prediction?.outer)
        if let p = prediction?.outer { errors += directed(p,outer) }
        if let inner = reference.infield { errors += directed(inner,prediction?.infield);if let p = prediction?.infield { errors += directed(p,inner) } }
        else if let p = prediction?.infield { errors += directed(p,nil) }
        var endpoint:Double?,angle:Double?
        if let a = reference.startFinish,let b = prediction?.startFinish {
            func d(_ a:TrackPoint,_ b:TrackPoint) -> Double { hypot((a.x-b.x)*Double(width),(a.y-b.y)*Double(height)) }
            endpoint = min((d(a.a,b.a)+d(a.b,b.b))/2,(d(a.a,b.b)+d(a.b,b.a))/2)
            let ax = (a.b.x-a.a.x)*Double(width),ay = (a.b.y-a.a.y)*Double(height),bx = (b.b.x-b.a.x)*Double(width),by = (b.b.y-b.a.y)*Double(height)
            angle = acos(min(1,abs(ax*bx+ay*by)/max(1e-12,hypot(ax,ay)*hypot(bx,by))))*180/Double.pi
        }
        return Self(detected:prediction != nil,falsePositive:false,drivableIoU:Double(intersection)/Double(max(1,union)),boundaryMeanPixels:errors.isEmpty ? nil : errors.reduce(0,+)/Double(errors.count),falseInfieldExclusion:Double(excluded)/Double(max(1,truthArea)),gateExpected:reference.startFinish != nil,gateDetected:prediction?.startFinish != nil,gateEndpointPixels:endpoint,gateAngleDegrees:angle)
    }
}
