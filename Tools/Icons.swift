// Generate the macOS icon family and an offline visual comparison from vector geometry.
// Run via Scripts/icons.sh. All coordinates below are in a 1024-point artboard.
import AppKit
import ImageIO
import UniformTypeIdentifiers

typealias F = CGFloat
typealias Point = CGPoint
let space = CGColorSpace(name:CGColorSpace.sRGB)!
func p(_ x:F,_ y:F) -> Point { Point(x:x,y:y) }
func color(_ value:Int, _ opacity:F = 1) -> CGColor {
    CGColor(srgbRed:CGFloat(value >> 16)/255,green:CGFloat(value >> 8 & 255)/255,blue:CGFloat(value & 255)/255,alpha:opacity)
}
func draw(_ width:Int,_ height:Int,_ work:(CGContext)->Void)->CGImage {
    let c=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
                    space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x:0,y:CGFloat(height))
    c.scaleBy(x:1,y:-1)
    c.interpolationQuality = .high
    work(c)
    return c.makeImage()!
}
func save(_ image:CGImage, _ path:String){
    let url=URL(fileURLWithPath:path) as CFURL
    let file=CGImageDestinationCreateWithURL(url,UTType.png.identifier as CFString,1,nil)!
    CGImageDestinationAddImage(file,image,nil)
    precondition(CGImageDestinationFinalize(file))
}
func gradient(_ c:CGContext, _ colors:[Int],_ from:Point,_ to:Point) {
    let g=CGGradient(colorsSpace:space,colors:colors.map { color($0) } as CFArray,locations:nil)!
    c.drawLinearGradient(g,start:from,end:to,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
}
// Continuous-curvature tile. Keep the 100 pt inset even in the smallest resource.
func tile()->CGPath {
    let path=CGMutablePath()
    path.move(to:p(512,100))
    for i in 0..<4 {
        let t=CGAffineTransform(translationX:512,y:512).rotated(by:CGFloat(i)*F.pi/2).translatedBy(x:-512,y:-512)
        path.addLine(to:p(637,100),transform:t)
        path.addCurve(to:p(839,136),control1:p(745,100),control2:p(798,109),transform:t)
        path.addCurve(to:p(888,185),control1:p(859,149),control2:p(875,165),transform:t)
        path.addCurve(to:p(924,387),control1:p(915,226),control2:p(924,279),transform:t)
        path.addLine(to:p(924,512),transform:t)
    }
    path.closeSubpath()
    return path
}
enum Direction:String,CaseIterable {
    case A, B, C, D, E, F
    var name:String {
        switch self {case .A:return "晴空";case .B:return "夜航";case .C:return "橘光";case .D:return "白瓷";case .E:return "冰晶";case .F:return "曜石"}
    }
    var colors:[Int] {
        switch self {
        case .A:return [0x32aeff,0x1479fc,0x1f4ce3]
        case .B:return [0x284451,0x122732,0x081421]
        case .C:return [0xfffefb,0xfffcf4,0xffefdc]
        case .D:return [0xf8fbff,0xdde9f9,0xb2c3dd]
        case .E:return [0x469eff,0x0b5cf5,0x03249c]
        case .F:return [0x9affdb,0x50eec6,0x16b6b0]
        }
    }
    func render(_ side:Int)->CGImage {
        let res=max(side,256)
        let img=draw(res,res){c in
            let k=CGFloat(res)/1024
            c.scaleBy(x:k,y:k)
            let base=tile()
            c.saveGState()
            c.setShadow(offset:CGSize(width:0,height:-10*k),blur:k*18,color:color(0x0a172b,0.23))
            c.addPath(base);c.setFillColor(color(colors[1]));c.fillPath()
            c.restoreGState()
            c.addPath(base);c.clip()
            gradient(c,colors,p(446,102),p(594,926))
            if [.D,.E,.F].contains(self) {
                glaze(c,base,self == .D ? 0x536480:0x00294b,0.29,-2,-14,30)
                glaze(c,base,0xffffff,0.67,0,7,15)
                glaze(c,base,0xffffff,0.4,0,-3,8)
            }
            c.addPath(base);c.setStrokeColor(color(0x0c141d,0.12));c.setLineWidth(5);c.strokePath()
            c.saveGState();c.translateBy(x:0,y:3)
            c.addPath(base);c.setStrokeColor(color(0xffffff,0.38));c.setLineWidth(4);c.strokePath()
            c.restoreGState()
            if side<=64 {
                c.translateBy(x:512,y:512)
                let mag:F = side<=32 ? 1.17 : 1.085
                c.scaleBy(x:mag,y:mag);c.translateBy(x:-512,y:-512)
            }
            switch self {
            case .A: sky(c,micro:side<=32)
            case .B: night(c,micro:side<=32)
            case .C: citrus(c,micro:side<=32)
            case .D: pearl(c,micro:side<=32)
            case .E: facets(c,micro:side<=32)
            case .F: comet(c,micro:side<=32)
            }
        }
        if res==side {return img}
        return draw(side,side){c in
            c.translateBy(x:0,y:CGFloat(side));c.scaleBy(x:1,y:-1)
            c.draw(img,in:CGRect(x:0,y:0,width:side,height:side))
        }
    }
    // A filled silhouette with ascending counters, drawn as actual cutouts.
    func sky(_ c:CGContext,micro:Bool){
        let path=CGMutablePath()
        path.move(to:p(512,338))
        path.addCurve(to:p(402,356),control1:p(471,338),control2:p(434,344))
        path.addLine(to:p(299,267))
        path.addCurve(to:p(244,293),control1:p(273,245),control2:p(244,261))
        path.addLine(to:p(244,471))
        path.addCurve(to:p(220,579),control1:p(230,505),control2:p(220,535))
        path.addCurve(to:p(418,764),control1:p(220,701),control2:p(296,764))
        path.addLine(to:p(606,764))
        path.addCurve(to:p(804,579),control1:p(728,764),control2:p(804,701))
        path.addCurve(to:p(780,471),control1:p(804,535),control2:p(794,505))
        path.addLine(to:p(780,293))
        path.addCurve(to:p(725,267),control1:p(780,261),control2:p(751,245))
        path.addLine(to:p(622,356))
        path.addCurve(to:p(512,338),control1:p(590,344),control2:p(553,338))
        path.closeSubpath()
        let n = micro ? 3:4
        let pitch:F=micro ? 124:99
        let width:F=micro ? 72:65
        for i in 0..<n {
            let x=512 + (CGFloat(i)-CGFloat(n-1)/2)*pitch-width/2
            let h:F=(micro ? 104:82)+CGFloat(i)*(micro ? 74:49)
            let r=CGRect(x:x,y:658-h,width:width,height:h)
            path.addRoundedRect(in:r,cornerWidth:width/2,cornerHeight:width/2)
        }
        c.saveGState()
        c.setShadow(offset:CGSize(width:0,height:-7*c.ctm.a),blur:12*c.ctm.a,color:color(0x1032a6,0.23))
        c.addPath(path);c.setFillColor(color(0xffffff));c.fillPath(using:.evenOdd)
        c.restoreGState()
    }
    // One open outline. The final leg of the contour is the tallest signal bar.
    func night(_ c:CGContext,micro:Bool){
        let w:F=micro ? 76:64
        let path=CGMutablePath()
        path.move(to:p(326,707))
        path.addCurve(to:p(248,558),control1:p(269,674),control2:p(248,613))
        path.addLine(to:p(248,311))
        path.addQuadCurve(to:p(283,294),control:p(248,268))
        path.addLine(to:p(389,392))
        path.addCurve(to:p(635,392),control1:p(463,357),control2:p(561,357))
        path.addLine(to:p(741,294))
        path.addQuadCurve(to:p(776,311),control:p(776,268))
        path.addLine(to:p(776,712))
        let n=micro ? 2:3
        for i in 0..<n {
            let x=776 - CGFloat(i+1)*(micro ? 151:114)
            path.move(to:p(x,712))
            path.addLine(to:p(x,475+CGFloat(i)*(micro ? 126:78)))
        }
        c.addPath(path.copy(strokingWithWidth:w,lineCap:.round,lineJoin:.round,miterLimit:1));c.clip()
        gradient(c,[0xe4fff9,0x5ef4cb,0x1bbbd9],p(330,267),p(571,792))
    }
    // An abstract cat built from four freestanding vertical facets.
    func citrus(_ c:CGContext,micro:Bool){
        let gap:F = micro ? 44:26
        let width:F=(578-gap*3)/4
        let colors=[[0xff9540,0xf66426],[0xffb62f,0xff8124],[0xff9130,0xff5c22],[0xff7553,0xe93a24]]
        for i in 0..<4 {
            let x=223+CGFloat(i)*(gap+width), x2=x+width
            let q=CGMutablePath()
            if i==0 || i==3 {
                let t=CGAffineTransform(translationX:i==3 ? 1024:0,y:0).scaledBy(x:i==3 ? -1:1,y:1)
                q.move(to:p(223,303),transform:t)
                q.addCurve(to:p(271,279),control1:p(223,271),control2:p(248,258),transform:t)
                q.addLine(to:p(223+width-10,301+width*0.74),transform:t)
                q.addQuadCurve(to:p(223+width,335+width*0.74),control:p(223+width,313+width*0.74),transform:t)
                q.addLine(to:p(223+width,708),transform:t)
                q.addQuadCurve(to:p(223+width-44,735),control:p(223+width,755),transform:t)
                q.addCurve(to:p(223,568),control1:p(234,691),control2:p(223,635),transform:t)
                q.closeSubpath()
            } else {
                let y:F=i==1 ? 498:393
                q.addRoundedRect(in:CGRect(x:x,y:y,width:x2-x,height:765-y),cornerWidth:width/2,cornerHeight:width/2)
            }
            c.saveGState();c.addPath(q);c.clip()
            gradient(c,colors[i],p(x,285),p(x2,750));c.restoreGState()
        }
    }

    // Rounded cat crest, with the two pinnae tangent to the cheeks.
    func porcelainShape()->CGPath {
        let q=CGMutablePath()
        q.move(to:p(512,299))
        q.addCurve(to:p(407,319),control1:p(474,299),control2:p(445,303))
        q.addCurve(to:p(274,223),control1:p(359,276),control2:p(309,210))
        q.addCurve(to:p(240,442),control1:p(226,239),control2:p(240,385))
        q.addCurve(to:p(195,592),control1:p(211,488),control2:p(195,543))
        q.addCurve(to:p(512,800),control1:p(195,745),control2:p(321,800))
        q.addCurve(to:p(829,592),control1:p(703,800),control2:p(829,745))
        q.addCurve(to:p(784,442),control1:p(829,543),control2:p(813,488))
        q.addCurve(to:p(750,223),control1:p(784,385),control2:p(798,239))
        q.addCurve(to:p(617,319),control1:p(715,210),control2:p(665,276))
        q.addCurve(to:p(512,299),control1:p(579,303),control2:p(550,299))
        q.closeSubpath()
        return q
    }
    func glaze(_ c:CGContext,_ path:CGPath,_ tint:Int,_ alpha:F,_ dx:F,_ dy:F,_ blur:F) {
        let k=hypot(c.ctm.a,c.ctm.b)
        c.saveGState()
        c.addPath(path);c.clip()
        c.setShadow(offset:CGSize(width:dx*k,height:-dy*k),blur:blur*k,color:color(tint,alpha))
        c.addRect(CGRect(x:-1400,y:-1400,width:3400,height:3400));c.addPath(path)
        c.setFillColor(color(tint));c.fillPath(using:.evenOdd);c.restoreGState()
    }
    func cast(_ c:CGContext,_ path:CGPath,_ tint:Int,_ alpha:F,_ dx:F,_ dy:F,_ blur:F,_ surface:Int){
        let k=hypot(c.ctm.a,c.ctm.b)
        c.saveGState();c.setShadow(offset:CGSize(width:dx*k,height:-dy*k),blur:blur*k,color:color(tint,alpha))
        c.addPath(path);c.setFillColor(color(surface));c.fillPath();c.restoreGState()
    }
    func plate(_ c:CGContext,_ path:CGPath,_ colors:[Int],_ top:Point,_ bottom:Point) {
        c.saveGState();c.addPath(path);c.clip()
        gradient(c,colors,top,bottom);c.restoreGState()
    }
    func pearl(_ c:CGContext,micro:Bool){
        let q=porcelainShape()
        cast(c,q,0x334668,0.37,0,32,52,0xd1dbee)
        cast(c,q,0x455379,0.22,0,14,19,0xd1dbee)
        plate(c,q,[0xffffff,0xfafcfe,0xe5edf9],p(450,286),p(543,831))
        glaze(c,q,0x7e91ba,0.27,-8,-24,36)
        glaze(c,q,0xffffff,0.92,6,15,29)
        glaze(c,q,0x8296b7,0.16,-6,-6,15)
        let n=micro ? 3:4
        let step:F=micro ? 127:108
        let width:F=micro ? 82:74
        for i in 0..<n{
            let x=512 + (CGFloat(i)-CGFloat(n-1)/2)*step-width/2
            let h:F=100+CGFloat(i)*(micro ? 92:60)
            let b=CGPath(roundedRect:CGRect(x:x,y:682-h,width:width,height:h),cornerWidth:width/2,cornerHeight:width/2,transform:nil)
            cast(c,b,0xffffff,1,0,8,6,0x1358ec)
            plate(c,b,[0x46bcff,0x157bff,0x0b55f5],p(435,385),p(520,674))
            glaze(c,b,0x0035af,0.65,0,7,12)
            glaze(c,b,0x04166e,0.22,1,1,6)
            glaze(c,b,0x9ccfff,0.32,-2,-4,6)
        }
    }
    // A broken loupe-like crescent with two ears. The indicator is set within
    // the same optical center, clear of both horns.
    func comet(_ c:CGContext,micro:Bool){
        let q=CGMutablePath()
        q.move(to:p(730,361))
        q.addLine(to:p(754,242))
        q.addQuadCurve(to:p(703,215),control:p(768,177))
        q.addLine(to:p(592,300))
        q.addCurve(to:p(432,300),control1:p(541,290),control2:p(483,290))
        q.addLine(to:p(321,215))
        q.addQuadCurve(to:p(270,242),control:p(256,177))
        q.addLine(to:p(294,361))
        q.addCurve(to:p(194,556),control1:p(237,403),control2:p(194,473))
        q.addCurve(to:p(510,795),control1:p(194,711),control2:p(331,795))
        q.addCurve(to:p(830,556),control1:p(701,795),control2:p(830,711))
        q.addCurve(to:p(730,361),control1:p(830,473),control2:p(787,403))
        q.closeSubpath()
        cast(c,q,0x0b1020,0.48,0,21,32,0x172631)
        plate(c,q,[0x3b4654,0x1a252c,0x10151d],p(493,218),p(544,753))
        glaze(c,q,0x01050e,0.74,-2,-11,25)
        glaze(c,q,0xb3d6d8,0.43,2,7,12)
        let n=micro ? 3:4
        let step:F=micro ? 126:103
        let width:F=micro ? 84:72
        for i in 0..<n {
            let x=512+(CGFloat(i)-CGFloat(n-1)/2)*step-width/2
            let h:F=85+CGFloat(i)*(micro ? 89:57)
            let b=CGPath(roundedRect:CGRect(x:x,y:665-h,width:width,height:h),cornerWidth:width/2,cornerHeight:width/2,transform:nil)
            plate(c,b,[0xf1fff9,0x6dffda,0x26dbbf],p(460,397),p(542,675))
            glaze(c,b,0x074545,0.46,0,6,8)
            glaze(c,b,0xffffff,0.7,0,-4,8)
        }
    }
    func facets(_ c:CGContext,micro:Bool){
        let pitch:F=micro ? 202:161
        let n=micro ? 3:4
        let width:F=micro ? 157:132
        let left=512-(pitch*CGFloat(n-1)+width)/2
        for i in 0..<n {
            let x=left+pitch*CGFloat(i),r=x+width
            let q=CGMutablePath()
            let ear=i==0 || i==n-1
            if ear {
                let t = CGAffineTransform(translationX:i==0 ? 0:1024,y:0).scaledBy(x:i==0 ? 1:-1,y:1)
                let l=left,edge=l+width
                q.move(to:p(l,284),transform:t)
                q.addCurve(to:p(l+66,252),control1:p(l,233),control2:p(l+30,223),transform:t)
                q.addLine(to:p(edge-18,252+0.82*(width-84)),transform:t)
                q.addQuadCurve(to:p(edge,344),control:p(edge,310),transform:t)
                q.addLine(to:p(edge,703),transform:t)
                q.addCurve(to:p(edge-54,736),control1:p(edge,737),control2:p(edge-25,751),transform:t)
                q.addCurve(to:p(l,590),control1:p(l+19,703),control2:p(l,663),transform:t)
                q.closeSubpath()
            } else {
                let y:F=i==1 ? 482:361
                q.addRoundedRect(in:CGRect(x:x,y:y,width:r-x,height:784-y),cornerWidth:width*0.5,cornerHeight:width*0.5)
            }
            cast(c,q,0x00196e,0.53,2,27,23,0x79abff)
            cast(c,q,0x053cc0,0.45,0,10,9,0xcae7ff)
            plate(c,q,[0xffffff,0xecf8ff,0xb9ddff],p(x,324),p(r,804))
            glaze(c,q,0x3f7ec6,0.5,-9,-15,20)
            glaze(c,q,0xffffff,0.86,8,13,13)
            glaze(c,q,0xffffff,0.8,-5,-3,7)
        }
    }

}

let selected=Direction(rawValue:CommandLine.arguments[1])!
let out=".build/qa"
let iconset=".build/icons/CiFi.iconset"
// ICNS stores Retina and standard PNG members separately. No external compiler.
func countField(_ count:Int)->Data {
    var bytes=UInt32(count).bigEndian
    return withUnsafeBytes(of:&bytes){Data($0)}
}
var members=Data()
let tags=[16:["icp4","ic11"],32:["icp5","ic12"],128:["ic07","ic13"],256:["ic08","ic14"],512:["ic09","ic10"]]
for i in [16,32,128,256,512] {
    for scale in 1...2 {
        let suffix=scale==1 ? "":"@2x"
        let path="\(iconset)/icon_\(i)x\(i)\(suffix).png"
        save(selected.render(i*scale),path)
        let png=try Data(contentsOf:URL(fileURLWithPath:path))
        members.append(Data(tags[i]![scale-1].utf8))
        members.append(countField(png.count+8))
        members.append(png)
    }
}
let output=Data("icns".utf8)+countField(members.count+8)+members
try output.write(to:URL(fileURLWithPath:"Resources/CiFi.icns"),options:.atomic)
for d in Direction.allCases {save(d.render(1024),"\(out)/icon-\(d.rawValue).png")}
for set in 0...1 {
let sheet=draw(1248,734){c in
    func text(_ title:String,_ x:F,_ y:F,_ size:F,_ weight:NSFont.Weight,_ ink:Int,align:F=0){
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(cgContext:c,flipped:true)
        let a=NSAttributedString(string:title,attributes:[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:NSColor(cgColor:color(ink))!])
        a.draw(at:p(x-align*a.size().width,y-a.size().height/2))
        NSGraphicsContext.restoreGraphicsState()
    }
    c.setFillColor(color(0xf5f6f8));c.fill(CGRect(x:0,y:0,width:1248,height:734))
    c.setFillColor(color(0x1b1e24));c.fill(CGRect(x:0,y:558,width:1248,height:176))
    text("CiFi",54,58,36,.bold,0x101721)
    text("See your signal.",146,62,20,.medium,0x65717f)
    text("应用图标",1194,60,18,.medium,0x4c5564,align:1)
    c.setFillColor(color(0xd6dbe1));c.fill(CGRect(x:54,y:109,width:1140,height:1))
    for (i,d) in Array(Direction.allCases.dropFirst(set*3).prefix(3)).enumerated(){
        let x=F(234+i*390)
        func place(_ side:Int,_ cx:F,_ cy:F) {
            let image=d.render(side>64 ? 1024:side)
            c.saveGState()
            c.translateBy(x:cx-F(side)/2,y:cy+F(side)/2);c.scaleBy(x:1,y:-1)
            c.draw(image,in:CGRect(x:0,y:0,width:side,height:side))
            c.restoreGState()
        }
        place(340,x,297)
        text("\(d.rawValue)   \(d.name)",x,500,24,.semibold,0x191d23,align:0.5)
        for (j,side) in [64,32,16].enumerated(){
            let center=x+F(j-1)*98
            place(side,center,632)
            text("\(side) px",center,687,14,.medium,0xb8bfcc,align:0.5)
        }
    }
}
save(sheet,set == 0 ? "\(out)/icons.png" : "\(out)/icons2.png")
}
