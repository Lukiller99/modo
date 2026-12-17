// Genera el icono de Modo: scripts/Modo.icns
// Uso: swift scripts/make-icon.swift <carpeta-salida>   (deja <carpeta>/Modo.iconset con los PNG)
// Diseño: plano y minimalista. Fondo grafito y un solo trazo, sin degradados, brillos ni sombras.
import AppKit

func draw(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Cuadrado redondeado estilo macOS (824/1024)
    let body = CGRect(x: s * 0.098, y: s * 0.098, width: s * 0.804, height: s * 0.804)
    NSColor(red: 0.12, green: 0.13, blue: 0.16, alpha: 1).setFill()
    NSBezierPath(roundedRect: body, xRadius: s * 0.18, yRadius: s * 0.18).fill()

    // El trazo: un zigzag (rayo de una sola línea)
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: s * x, y: s * y) }
    let zig = NSBezierPath()
    zig.move(to: p(0.60, 0.80)); zig.line(to: p(0.38, 0.49)); zig.line(to: p(0.62, 0.49)); zig.line(to: p(0.40, 0.20))
    zig.lineWidth = s * 0.0625; zig.lineJoinStyle = .round; zig.lineCapStyle = .round
    NSColor.white.setStroke(); zig.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let dir = out + "/Modo.iconset"
try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try draw(size: base).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base).png"))
    try draw(size: base * 2).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base)@2x.png"))
}
print("✔ \(dir)")
