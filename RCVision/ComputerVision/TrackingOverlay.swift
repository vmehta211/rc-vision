import Foundation
import CoreImage

public enum TrackingOverlay {
    /// Applies only to the encoding image; original capture buffers stay untouched.
    public static func draw(on image: CIImage, box: TrackBox?, line: FinishLine?, boundary: BoundarySnapshot? = nil, tape: TapeScanSnapshot? = nil, showGeometry: Bool = true) -> CIImage {
        let extent = image.extent
        let thickness = max(2, extent.width / 480)
        var output = image
        func strip(_ rect: CGRect, color: CIColor) {
            output = CIImage(color: color).cropped(to: rect.intersection(extent)).composited(over: output)
        }
        let activePolygons = (showGeometry ? boundary : nil).map { ([$0.outer].compactMap { $0 } + $0.exclusions) } ?? []
        let proposedPolygons = (showGeometry ? tape?.proposal : nil).map { [$0.outer] + [$0.infield].compactMap { $0 } } ?? []
        for (polygons,color) in [(activePolygons,CIColor(red:1,green:0.35,blue:0.05,alpha:0.85)),(proposedPolygons,CIColor(red:0.2,green:0.9,blue:1,alpha:1))] {
            for polygon in polygons {
                for i in polygon.points.indices {
                    let a = polygon.points[i], b = polygon.points[(i+1)%polygon.points.count]
                    let x = extent.minX+a.x*extent.width, y = extent.minY+(1-a.y)*extent.height
                    let dx = (b.x-a.x)*extent.width, dy = (a.y-b.y)*extent.height
                    let segment = CIImage(color:color)
                        .cropped(to:CGRect(x:0,y:-thickness/2,width:hypot(dx,dy),height:thickness))
                        .transformed(by:CGAffineTransform(rotationAngle:atan2(dy,dx)))
                        .transformed(by:CGAffineTransform(translationX:x,y:y))
                    output = segment.composited(over:output).cropped(to:extent)
                }
            }
        }
        if showGeometry, let gate = tape?.proposal?.startFinish {
            let a = CGPoint(x:extent.minX+gate.a.x*extent.width,y:extent.minY+(1-gate.a.y)*extent.height)
            let b = CGPoint(x:extent.minX+gate.b.x*extent.width,y:extent.minY+(1-gate.b.y)*extent.height)
            let segment = CIImage(color:CIColor(red:1,green:0.15,blue:0.85,alpha:1))
                .cropped(to:CGRect(x:0,y:-thickness,width:hypot(b.x-a.x,b.y-a.y),height:thickness*2))
                .transformed(by:CGAffineTransform(rotationAngle:atan2(b.y-a.y,b.x-a.x)))
                .transformed(by:CGAffineTransform(translationX:a.x,y:a.y))
            output = segment.composited(over:output).cropped(to:extent)
        }
        if showGeometry, let line {
            let a = CGPoint(x: extent.minX + line.a.x * extent.width, y: extent.minY + (1 - line.a.y) * extent.height)
            let b = CGPoint(x: extent.minX + line.b.x * extent.width, y: extent.minY + (1 - line.b.y) * extent.height)
            let length = hypot(b.x-a.x,b.y-a.y)
            let segment = CIImage(color: CIColor(red:1,green:0.85,blue:0,alpha:0.9)).cropped(to:CGRect(x:0,y:-thickness/2,width:length,height:thickness))
                .transformed(by:CGAffineTransform(rotationAngle:atan2(b.y-a.y,b.x-a.x))).transformed(by:CGAffineTransform(translationX:a.x,y:a.y))
            output = segment.composited(over:output).cropped(to:extent)
        }
        if let box, box.isValid {
            let rect = CGRect(x:extent.minX + box.x * extent.width,y:extent.minY + (1-box.y-box.height) * extent.height,width:box.width * extent.width,height:box.height * extent.height)
            let color = boundary?.isOutside == true ? CIColor(red:1,green:0,blue:0,alpha:1) : CIColor(red:0,green:1,blue:0.15,alpha:1)
            strip(CGRect(x:rect.minX,y:rect.minY,width:rect.width,height:thickness),color:color)
            strip(CGRect(x:rect.minX,y:rect.maxY-thickness,width:rect.width,height:thickness),color:color)
            strip(CGRect(x:rect.minX,y:rect.minY,width:thickness,height:rect.height),color:color)
            strip(CGRect(x:rect.maxX-thickness,y:rect.minY,width:thickness,height:rect.height),color:color)
        }
        return output.cropped(to:extent)
    }
}
