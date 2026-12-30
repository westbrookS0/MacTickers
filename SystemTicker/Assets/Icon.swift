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
    let tiny = pixels <= 32
    func roundRect(_ inset: CGFloat, _ radius: CGFloat) -> CGPath {
        CGPath(roundedRect: CGRect(x: inset, y: inset, width: 1024 - 2*inset, height: 1024 - 2*inset),
               cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    // The pins are shortened and simplified for the smallest Finder sizes.
    let pins = CGMutablePath()
    let count = tiny ? 3 : 4
    for i in 0..<count {
        let n = CGFloat(i) - CGFloat(count-1)/2
        let x: CGFloat = 512 + n * (tiny ? 142 : 101)
        let tip: CGFloat = tiny ? 199 : 196
        func addPin(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) {
            pins.move(to: CGPoint(x:x0,y:y0))
            pins.addLine(to: CGPoint(x:x1,y:y1))
        }
        addPin(x,tip,x,300)
        addPin(x,1024-tip,x,724)
        addPin(tip,x,300,x)
        addPin(1024-tip,x,724,x)
    }
    let die = roundRect(267, 86)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10*scale), blur: 19*scale, color: ink(0x02091c,0.82))
    c.setFillColor(ink(0x254f85))
    c.addPath(die)
    c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.setLineWidth(tiny ? 48 : 35)
    c.addPath(pins)
    c.replacePathWithStrokedPath()
    c.clip()
    shade([ink(0x9bd6ff),ink(0x69afff),ink(0x437def)],CGPoint(x:360,y:180),CGPoint(x:645,y:844))
    c.restoreGState()
    c.saveGState()
    c.addPath(die)
    c.clip()
    shade([ink(0x183452),ink(0x0a1831),ink(0x102749)],CGPoint(x:415,y:220),CGPoint(x:595,y:776))
    halo(518, 416, 332, 0x039aab, 0.16)
    if !tiny {
        let grid = CGMutablePath()
        for i in -2...2 {
            let m = 512 + CGFloat(i)*82
            grid.move(to: CGPoint(x:m,y:270))
            grid.addLine(to:CGPoint(x:m,y:754))
            grid.move(to:CGPoint(x:270,y:m))
            grid.addLine(to:CGPoint(x:754,y:m))
        }
        stroke(grid, 2.5, ink(0x97c4ff, 0.11))
    }
    let main = line([(340,548),(404,548),(467,395),(547,619),(608,487),(677,433)])
    let area = main.mutableCopy()!
    area.addLine(to:CGPoint(x:677,y:744))
    area.addLine(to:CGPoint(x:340,y:744))
    area.closeSubpath()
    c.saveGState()
    c.addPath(area)
    c.clip()
    shade([ink(0x27f6bc,0.4),ink(0x1ee1c8,0)],CGPoint(x:512,y:410),CGPoint(x:512,y:712))
    c.restoreGState()
    c.restoreGState()
    c.saveGState()
    c.setLineWidth(tiny ? 48 : 38)
    c.addPath(die)
    c.replacePathWithStrokedPath()
    c.clip()
    shade([ink(0xb1edff),ink(0x66b4ff),ink(0x4a86ff)],CGPoint(x:362,y:246),CGPoint(x:657,y:791))
    c.restoreGState()
    if !tiny {
        stroke(roundRect(250, 103), 3, ink(0xcff8ff,0.46))
        stroke(roundRect(287, 66), 4, ink(0x071736,0.54))
    }
    c.saveGState()
    c.setShadow(offset: .zero, blur: 30*scale, color: ink(0x11f4cd, 0.54))
    stroke(main, tiny ? 56 : 45, ink(0x14eec4,0.89))
    c.restoreGState()
    c.saveGState()
    c.setLineWidth(tiny ? 56 : 45)
    c.addPath(main)
    c.replacePathWithStrokedPath()
    c.clip()
    shade([ink(0x99ffe5),ink(0x27f7c8),ink(0x00dcd6)],CGPoint(x:539,y:392),CGPoint(x:460,y:641))
    c.restoreGState()
    halo(677, 433, 82, 0x64ffcf, 0.34)
    circle(677, 433, tiny ? 35 : 34, ink(0x92ffdb))
    if !tiny { circle(677, 433, 16, ink(0xeffffa)) }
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
