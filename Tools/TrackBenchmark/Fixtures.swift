import Foundation
import CoreVideo
import RCVisionCore

/// Procedural CV inputs, not training images and not evidence of real-world accuracy.
func makeFixtures(_ directory:URL) throws {
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    let w=320,h=240
    func polygon(_ ps:[(Double,Double)]) -> TrackPolygon {TrackPolygon(points:ps.map{TrackPoint(x:$0.0,y:$0.1)})}
    let outerA=polygon([(0.08,0.1),(0.93,0.1),(0.93,0.9),(0.08,0.9)]),innerA=polygon([(0.36,0.32),(0.65,0.32),(0.65,0.68),(0.36,0.68)])
    let outerB=polygon([(0.12,0.18),(0.42,0.12),(0.48,0.2),(0.83,0.23),(0.94,0.5),(0.8,0.88),(0.25,0.92),(0.08,0.6)]),innerB=polygon([(0.32,0.4),(0.62,0.38),(0.72,0.55),(0.58,0.7),(0.36,0.65)])
    let gateA=FinishLine(a:TrackPoint(x:0.08,y:0.5),b:TrackPoint(x:0.36,y:0.5)),gateB=FinishLine(a:TrackPoint(x:0.0895238095,y:0.5),b:TrackPoint(x:0.336,y:0.5))
    let a=CourseConfiguration(outer:outerA,infield:innerA,startFinish:gateA),b=CourseConfiguration(outer:outerB,infield:innerB,startFinish:gateB)
    try encode(Reference(course:a),directory.appendingPathComponent("layout-a.json"));try encode(Reference(course:b),directory.appendingPathComponent("layout-b.json"))
    let fixtures:[(String,String,(Double,Double,Double),CourseConfiguration?,String)] = [
        ("blue","development",(0.12,0.30,0.78),a,"layout-a.json"),
        ("red","development",(0.75,0.12,0.12),a,"layout-a.json"),
        ("green","development",(0.12,0.70,0.20),a,"layout-a.json"),
        ("white","development",(0.95,0.95,0.95),a,"layout-a.json"),
        ("charcoal","heldout",(0.12,0.12,0.12),b,"layout-b.json"),
        ("yellow","heldout",(0.95,0.80,0.12),b,"layout-b.json"),
        ("blue-perspective","heldout",(0.15,0.28,0.80),b,"layout-b.json"),
        ("empty","development",(0,0,0),nil,""),
        ("solid","development",(0.12,0.30,0.78),nil,""),
        ("open","development",(0.12,0.30,0.78),a,""),
        ("empty-light","heldout",(0,0,0),nil,""),
        ("solid-red","heldout",(0.75,0.12,0.12),nil,""),
        ("room-corner","heldout",(0.12,0.12,0.12),nil,"")]
    var cases:[BenchmarkCase]=[]
    func lineDistance(_ x:Double,_ y:Double,_ a:TrackPoint,_ b:TrackPoint) -> Double {
        let ax=a.x*Double(w),ay=a.y*Double(h),dx=(b.x-a.x)*Double(w),dy=(b.y-a.y)*Double(h)
        let t=max(0,min(1,((x-ax)*dx+(y-ay)*dy)/max(1e-12,dx*dx+dy*dy)))
        return hypot(x-ax-t*dx,y-ay-t*dy)
    }
    for (id,split,color,course,reference) in fixtures {
        var raw:CVPixelBuffer?;CVPixelBufferCreate(kCFAllocatorDefault,w,h,kCVPixelFormatType_32BGRA,nil,&raw)
        let buffer=raw!;CVPixelBufferLockBaseAddress(buffer,[])
        let bytes=CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to:UInt8.self),pitch=CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<h {for x in 0..<w {
            var hit=id.hasPrefix("solid")
            if let course {
                for polygon in [course.outer,course.infield].compactMap({$0}) {
                    for i in polygon.points.indices where lineDistance(Double(x),Double(y),polygon.points[i],polygon.points[(i+1)%polygon.points.count])<=2 {
                        if !(id=="open" && x>280 && (60...180).contains(y)) {hit=true}
                    }
                }
                if let l=course.startFinish,lineDistance(Double(x),Double(y),l.a,l.b)<=2 {hit=true}
            }
            if id=="room-corner" {hit=(x==80 && y<180)||(y==180 && x>80)}
            let floor=(id=="empty-light" ? 0.75:0.58)+Double((x/64+y/48)%2)*0.015
            let rgb=hit ? color:(floor+0.03,floor,floor-0.03),i=y*pitch+x*4
            bytes[i]=UInt8(max(0,min(255,rgb.2*255)));bytes[i+1]=UInt8(max(0,min(255,rgb.1*255)));bytes[i+2]=UInt8(max(0,min(255,rgb.0*255)));bytes[i+3]=255
        }}
        CVPixelBufferUnlockBaseAddress(buffer,[])
        try writeFrame(buffer,0,directory.appendingPathComponent(id+".rcframe"))
        cases.append(BenchmarkCase(id:id,session:"synthetic-"+id,split:split,frame:id+".rcframe",reference:reference.isEmpty ? nil:reference,ignored:[]))
    }
    try encode(Manifest(version:1,cases:cases),directory.appendingPathComponent("manifest.json"))
    print("Created \(cases.count) synthetic color/topology challenges. These are not real footage or training data.")
}
