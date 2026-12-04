// 画安装映像窗口的背景图。由 make-dmg.sh 调用：dmg-background.swift <输出目录>
// 输出 background.png（1x）和 background@2x.png（2x）。尺寸、位置和 make-dmg.sh 里的窗口布局一一对应。
// 取色照 Design/logo/README.md 第 2 节：浅灰底、标题灰、标签灰、墨绿只做箭头这一处点睛。
import AppKit

let width: CGFloat = 640
let height: CGFloat = 400
/// 两个图标的中心（以窗口左上角为原点，单位点），和 make-dmg.sh 的 position 一致。
let appCenter = CGPoint(x: 170, y: 190)
let folderCenter = CGPoint(x: 470, y: 190)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

let page = color(0xF3F4F4)
let titleInk = color(0x303638)
let labelInk = color(0x687277)
let accent = color(0x2D5350)

func render(scale: CGFloat, to url: URL) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    // 换成左上角为原点，和访达窗口里的坐标一致。
    let cg = context.cgContext
    cg.translateBy(x: 0, y: height)
    cg.scaleBy(x: 1, y: -1)

    page.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()

    // 两个图标下方各一块很淡的底，让图标和文字名稳稳落在上面。
    for center in [appCenter, folderCenter] {
        let tile = NSBezierPath(roundedRect: NSRect(x: center.x - 92, y: center.y - 92, width: 184, height: 200),
                                xRadius: 22, yRadius: 22)
        color(0x303638, 0.035).setFill()
        tile.fill()
    }

    // 指向箭头：一条细线加一个开口的箭头尖，墨绿。
    let arrowY = appCenter.y
    let start = appCenter.x + 104, end = folderCenter.x - 104
    let line = NSBezierPath()
    line.move(to: NSPoint(x: start, y: arrowY))
    line.line(to: NSPoint(x: end, y: arrowY))
    line.move(to: NSPoint(x: end - 11, y: arrowY - 11))
    line.line(to: NSPoint(x: end, y: arrowY))
    line.line(to: NSPoint(x: end - 11, y: arrowY + 11))
    line.lineWidth = 3
    line.lineCapStyle = .round
    line.lineJoinStyle = .round
    accent.setStroke()
    line.stroke()

    func draw(_ text: String, size: CGFloat, weight: NSFont.Weight, ink: NSColor, centerX: CGFloat, top: CGFloat) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: ink, .paragraphStyle: style,
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        let box = string.boundingRect(with: NSSize(width: width, height: 100), options: [.usesLineFragmentOrigin])
        // 翻转后的坐标里画字要再翻回来，否则字是倒的。
        cg.saveGState()
        cg.translateBy(x: 0, y: top + box.height)
        cg.scaleBy(x: 1, y: -1)
        string.draw(in: NSRect(x: centerX - width / 2, y: 0, width: width, height: box.height))
        cg.restoreGState()
    }

    draw("把左边的图标拖到右边的“应用程序”文件夹", size: 15, weight: .medium, ink: titleInk, centerX: width / 2, top: 318)
    draw("拖好后在“应用程序”里打开 Cyano Voice Typing", size: 12, weight: .regular, ink: labelInk,
         centerX: width / 2, top: 344)

    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try data.write(to: url)
}

@main
enum DMGBackground {
    static func main() throws {
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try render(scale: 1, to: output.appending(path: "background.png"))
        try render(scale: 2, to: output.appending(path: "background@2x.png"))
    }
}
