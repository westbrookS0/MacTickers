import Foundation
import CoreGraphics
import ImageIO

// Build with ./build-icon.sh. All geometry is expressed in a 1024-point artboard.
private let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
private func ink(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [
        CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255,
        CGFloat(hex & 255) / 255, alpha
    ])!
}
private func plate(_ inset: CGFloat) -> CGPath {
    let h = 412 - inset
    let r = h / 412
    let p = CGMutablePath()
    // Gently flatten the start and end of each quarter-circle.
    for i in 0..<4 {
        func v(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let a = (x - 412) * r, b = (y - 412) * r
            switch i {
            case 0: return CGPoint(x: 512 + a, y: 512 + b)
            case 1: return CGPoint(x: 512 - b, y: 512 + a)
            case 2: return CGPoint(x: 512 - a, y: 512 - b)
            default: return CGPoint(x: 512 + b, y: 512 - a)
            }
        }
        if i == 0 { p.move(to: v(412, 0)) }
        p.addLine(to: v(548, 0))
        p.addCurve(to: v(739, 30), control1: v(647, 0), control2: v(696, 5))
        p.addCurve(to: v(794, 85), control1: v(762, 43), control2: v(781, 62))
        p.addCurve(to: v(824, 276), control1: v(819, 128), control2: v(824, 177))
        p.addLine(to: v(824, 412))
    }
    p.closeSubpath()
    return p
}

private func icon(_ pixels: Int) -> CGImage {
    let scale = CGFloat(pixels) / 1024
    let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                      space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: CGFloat(pixels))
    c.scaleBy(x: scale, y: -scale)
    c.setLineJoin(.round)
    c.setLineCap(.round)
    func shade(_ colors: [CGColor], _ from: CGPoint, _ to: CGPoint) {
        let ramp = CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
        c.drawLinearGradient(ramp, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    func halo(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: Int, _ alpha: CGFloat) {
        let ramp = CGGradient(colorsSpace: rgb, colors: [ink(color, alpha), ink(color, 0)] as CFArray, locations: nil)!
        let p = CGPoint(x: x, y: y)
        c.drawRadialGradient(ramp, startCenter: p, startRadius: 0, endCenter: p, endRadius: radius, options: [])
    }
    func stroke(_ path: CGPath, _ width: CGFloat, _ color: CGColor) {
        c.setLineWidth(width)
        c.setStrokeColor(color)
        c.addPath(path)
        c.strokePath()
    }
    func line(_ points: [(CGFloat,CGFloat)]) -> CGMutablePath {
        let p = CGMutablePath()
        p.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        return p
    }
    func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: CGColor) {
        c.setFillColor(color)
        c.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }
    let bg = plate(0)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -14 * scale), blur: 19 * scale, color: ink(0x030c18, 0.36))
    c.setFillColor(ink(0x0c1628))
    c.addPath(bg)
    c.fillPath()
    c.restoreGState()
    c.addPath(bg)
    c.clip()
    shade([ink(0x1e3b58),ink(0x0f213b),ink(0x091227)], CGPoint(x: 385,y: 100),CGPoint(x: 600,y: 930))
    halo(790, 170, 490, 0x197887, 0.36)
    halo(260, 800, 465, 0x1a56c4, 0.19)
    if pixels >= 48 {
        let grid = CGMutablePath()
        for i in -2...2 {
            let m = 512 + CGFloat(i)*119
            grid.addLines(between: [CGPoint(x:m,y:168),CGPoint(x:m,y:856)])
            grid.move(to:CGPoint(x:168,y:m))
            grid.addLine(to:CGPoint(x:856,y:m))
            grid.move(to:CGPoint(x:m+119,y:168))
        }
        c.saveGState()
        c.addPath(CGPath(roundedRect:CGRect(x:172,y:172,width:680,height:680),cornerWidth:123,cornerHeight:123,transform:nil))
        c.clip()
        stroke(grid, 2.8, ink(0x97c4ff, 0.12))
        c.restoreGState()
        for i in -2...2 {
            for j in -2...2 {
                circle(512+CGFloat(i)*119, 512+CGFloat(j)*119, 4, ink(0xb8d9ff,0.26))
            }
        }
    }
    let main = line([(218,567),(311,567),(413,333),(539,647),(639,437),(707,437),(794,295)])
    let under = line([(218,716),(308,654),(408,706),(491,559),(586,721),(684,585),(801,585)])
    func chart(_ p: CGMutablePath, _ width: CGFloat, _ base: Int, _ top: Int, _ bottom: Int, _ topY: CGFloat, _ fill: CGFloat) {
        c.saveGState()
        let area = p.mutableCopy()!
        area.addLine(to: CGPoint(x: p.currentPoint.x, y: 850))
        area.addLine(to: CGPoint(x: 218, y: 850))
        area.closeSubpath()
        c.addPath(area)
        c.clip()
        shade([ink(base, fill),ink(base, 0)], CGPoint(x:500,y:topY),CGPoint(x:500,y:820))
        c.restoreGState()
        c.saveGState()
        c.setShadow(offset: .zero, blur: 36 * scale, color: ink(base, 0.44))
        stroke(p, width * 0.95, ink(base, 0.65))
        c.restoreGState()
        c.saveGState()
        c.setLineWidth(width)
        c.addPath(p)
        c.replacePathWithStrokedPath()
        c.clip()
        shade([ink(top),ink(bottom)],CGPoint(x:640,y:topY),CGPoint(x:410,y:740))
        c.restoreGState()
    }
    if pixels > 16 {
        chart(under, pixels > 32 ? 31 : 39, 0x3389ff, 0x61b9ff, 0x367cfa, 549, 0.25)
    }
    chart(main, pixels > 32 ? 57 : 68, 0x00f4c0, 0x82ffda, 0x04ddd1, 305, 0.30)
    halo(794, 295, 100, 0x64ffcf, 0.37)
    circle(794, 295, pixels <= 32 ? 46 : 44, ink(0x93ffdd))
    if pixels >= 48 { circle(794, 295, 22, ink(0xe7fff9)) }
    if pixels > 32 {
        stroke(plate(2.7), 5, ink(0x000d22, 0.64))
        c.saveGState()
        c.addPath(plate(6))
        c.setLineWidth(5)
        c.replacePathWithStrokedPath()
        c.clip()
        shade([ink(0xd0fbff,0.39),ink(0xb0d7ff,0.12),ink(0xa2d5ff,0.06)], CGPoint(x:512,y:100),CGPoint(x:512,y:924))
        c.restoreGState()
    }
    return c.makeImage()!
}

let directory = URL(fileURLWithPath:"AppIcon.iconset", isDirectory:true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories:true)
for size in [16,32,128,256,512] {
    for factor in [1,2] {
        let name = "icon_\(size)x\(size)" + (factor == 2 ? "@2x" : "") + ".png"
        let destination = CGImageDestinationCreateWithURL(directory.appendingPathComponent(name) as CFURL,"public.png" as CFString,1,nil)!
        CGImageDestinationAddImage(destination,icon(size*factor),nil)
        precondition(CGImageDestinationFinalize(destination))
    }
}

// The modern ICNS variant stores ten standard Retina and 1x PNG chunks.
func chunk(_ tag: String, _ data: Data) -> Data {
    precondition(tag.utf8.count == 4)
    var count = UInt32(data.count + 8).bigEndian
    return Data(tag.utf8) + withUnsafeBytes(of:&count) { Data($0) } + data
}
let types: [(String,String)] = [
    ("icp4","16x16"), ("ic11","16x16@2x"), ("icp5","32x32"), ("ic12","32x32@2x"),
    ("ic07","128x128"), ("ic13","128x128@2x"), ("ic08","256x256"), ("ic14","256x256@2x"),
    ("ic09","512x512"), ("ic10","512x512@2x")
]
var entries = Data()
for (type,name) in types {
    entries += chunk(type,try Data(contentsOf:directory.appendingPathComponent("icon_\(name).png")))
}
let archive = URL(fileURLWithPath:"AppIcon.icns")
try chunk("icns",entries).write(to:archive,options:.atomic)
try Data(contentsOf:directory.appendingPathComponent("icon_256x256.png")).write(to:URL(fileURLWithPath:"AppIcon.png"),options:.atomic)
if let source = CGImageSourceCreateWithURL(archive as CFURL,nil) {
    let sizes = (0..<CGImageSourceGetCount(source)).compactMap { index in CGImageSourceCreateImageAtIndex(source,index,nil)?.width }.sorted()
    print("ICNS decoded pixel widths:", sizes)
    guard Set(sizes).isSuperset(of:[16,32,64,128,256,512,1024]) else { exit(1) }
} else {
    print("Failed to decode ICNS")
    exit(1)
}
