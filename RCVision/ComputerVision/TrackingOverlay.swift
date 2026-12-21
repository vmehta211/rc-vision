import Foundation
import CoreImage

public enum TrackingOverlay {
    /// Applies only to the encoding image; original capture buffers stay untouched.
    public static func draw(on image: CIImage, box: TrackBox?, line: FinishLine?) -> CIImage {
        let extent = image.extent
        let thickness = max(2, extent.width / 480)
        var output = image
        func strip(_ rect: CGRect, color: CIColor) {
            output = CIImage(color: color).cropped(to: rect.intersection(extent)).composited(over: output)
        }
        if let line {
            let a = CGPoint(x: extent.minX + line.a.x * extent.width, y: extent.minY + (1 - line.a.y) * extent.height)
            let b = CGPoint(x: extent.minX + line.b.x * extent.width, y: extent.minY + (1 - line.b.y) * extent.height)
            let length = hypot(b.x-a.x,b.y-a.y)
            let segment = CIImage(color: CIColor(red:1,green:0.85,blue:0,alpha:0.9)).cropped(to:CGRect(x:0,y:-thickness/2,width:length,height:thickness))
                .transformed(by:CGAffineTransform(rotationAngle:atan2(b.y-a.y,b.x-a.x))).transformed(by:CGAffineTransform(translationX:a.x,y:a.y))
            output = segment.composited(over:output).cropped(to:extent)
        }
        if let box, box.isValid {
            let rect = CGRect(x:extent.minX + box.x * extent.width,y:extent.minY + (1-box.y-box.height) * extent.height,width:box.width * extent.width,height:box.height * extent.height)
            let color = CIColor(red:0,green:1,blue:0.15,alpha:1)
            strip(CGRect(x:rect.minX,y:rect.minY,width:rect.width,height:thickness),color:color)
            strip(CGRect(x:rect.minX,y:rect.maxY-thickness,width:rect.width,height:thickness),color:color)
            strip(CGRect(x:rect.minX,y:rect.minY,width:thickness,height:rect.height),color:color)
            strip(CGRect(x:rect.maxX-thickness,y:rect.minY,width:thickness,height:rect.height),color:color)
        }
        return output.cropped(to:extent)
    }
}
