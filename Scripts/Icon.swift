import AppKit
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let length = size*scale
        let rgb = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data:nil,width:length,height:length,bitsPerComponent:8,bytesPerRow:0,space:rgb,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        let f = CGFloat(length)/1024
        ctx.scaleBy(x:f,y:f)
        let base = CGPath(roundedRect:CGRect(x:76,y:76,width:872,height:872),cornerWidth:200,cornerHeight:200,transform:nil)
        ctx.saveGState()
        ctx.setShadow(offset:CGSize(width:0,height:-14*f),blur:25*f,color:CGColor(gray:0,alpha:0.24))
        ctx.addPath(base);ctx.setFillColor(CGColor(gray:1,alpha:1));ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(base);ctx.clip()
        let colors = [CGColor(red:0.055,green:0.55,blue:0.45,alpha:1),CGColor(red:0.014,green:0.22,blue:0.24,alpha:1)]
        ctx.drawLinearGradient(CGGradient(colorsSpace:rgb,colors:colors as CFArray,locations:[0,1])!,start:CGPoint(x:270,y:950),end:CGPoint(x:660,y:74),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        func bubble(_ x:CGFloat,_ y:CGFloat,_ color:CGColor) {
            ctx.setFillColor(color)
            ctx.addPath(CGPath(roundedRect:CGRect(x:x,y:y,width:443,height:347),cornerWidth:108,cornerHeight:108,transform:nil))
            ctx.fillPath()
            ctx.move(to:CGPoint(x:x+82,y:y+20));ctx.addLine(to:CGPoint(x:x+67,y:y-76))
            ctx.addLine(to:CGPoint(x:x+214,y:y+20));ctx.fillPath()
        }
        bubble(210,435,CGColor(red:0.62,green:0.97,blue:0.77,alpha:1))
        ctx.setStrokeColor(colors[1]);ctx.setLineWidth(32)
        ctx.strokePath()
        ctx.setFillColor(CGColor(red:0.035,green:0.39,blue:0.35,alpha:1))
        ctx.addPath(CGPath(roundedRect:CGRect(x:331,y:239,width:507,height:407),cornerWidth:134,cornerHeight:134,transform:nil));ctx.fillPath()
        bubble(363,270,CGColor(gray:1,alpha:1))
        ctx.setFillColor(colors[1])
        for x in [468,563,658] { ctx.fillEllipse(in:CGRect(x:x,y:409,width:55,height:55)) }
        let png=NSBitmapImageRep(cgImage:ctx.makeImage()!).representation(using:.png,properties:[:])!
        try png.write(to:dir.appendingPathComponent("icon_\(size)x\(size)\(scale==2 ? "@2x":"").png"))
    }
}
