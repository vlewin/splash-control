// menu-render.swift: draws a status menu off screen, whole, from a list of rows.
// No window, no focus change, no screenshot pieces. It is a drawing with the system
// fonts, colours and SF Symbols, not a capture of the real NSMenu.
// usage: swift scripts/menu-render.swift <spec.json> <out.png>
// spec: [{"title":"Before","rows":[{"text":"Server error","style":"error-dim"},{"sep":true},
//         {"text":"Settings…","icon":"gear","key":"S"}]}, ...]
// style: normal | status (grey, disabled line such as "Ready") | error (bold, full systemRed)
//        | error-dim (what a disabled red item looks like)
// The menu is as wide as its longest row. macOS adds a gear to "Settings…" by itself, so the script does too.
import AppKit

struct Row: Decodable { var text: String?; var style: String?; var icon: String?; var key: String?; var sep: Bool? }
struct Menu: Decodable { var title: String; var rows: [Row] }

let args = CommandLine.arguments
guard args.count == 3, let data = FileManager.default.contents(atPath: args[1]) else {
    print("usage: menu-render.swift <spec.json> <out.png>"); exit(2)
}
let menus = try JSONDecoder().decode([Menu].self, from: data)
let rowH: CGFloat = 24, sepH: CGFloat = 11, pad: CGFloat = 6, gap: CGFloat = 28
let size = NSFont.menuFont(ofSize: 0).pointSize

func iconName(_ r: Row) -> String? { r.icon ?? (r.text == "Settings…" ? "gear" : nil) }
func fontFor(_ r: Row) -> NSFont { r.style == "error" ? .boldSystemFont(ofSize: size) : .menuFont(ofSize: 0) }
func textWidth(_ s: String, _ f: NSFont) -> CGFloat { NSAttributedString(string: s, attributes: [.font: f]).size().width }
for r in menus.flatMap(\.rows) where !["normal", "status", "error", "error-dim"].contains(r.style ?? "normal") {
    print("FAIL: unknown style \(r.style!)"); exit(1)
}
let menuW = menus.flatMap(\.rows).reduce(CGFloat(176)) { w, r in
    let key = r.key.map { textWidth("⌘ " + $0, .menuFont(ofSize: 0)) + 24 } ?? 0
    return max(w, ceil((iconName(r) != nil ? 36 : 14) + textWidth(r.text ?? "", fontFor(r)) + key + 14))
}

func menuHeight(_ m: Menu) -> CGFloat { m.rows.reduce(2 * pad) { $0 + ($1.sep == true ? sepH : rowH) } }

final class Canvas: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ r: NSRect) {
        NSColor(white: 0.93, alpha: 1).setFill(); bounds.fill()
        var x = gap
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let dark = name == .darkAqua
            NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                for m in menus { drawMenu(m, x: x, dark: dark); x += menuW + gap }
            }
        }
    }
    func text(_ s: String, _ f: NSFont, _ c: NSColor, x: CGFloat, midY: CGFloat, right: Bool = false) {
        let a = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c])
        let z = a.size()
        a.draw(at: NSPoint(x: right ? x - z.width : x, y: midY - z.height / 2))
    }
    func drawMenu(_ m: Menu, x: CGFloat, dark: Bool) {
        text(m.title + (dark ? ", dark" : ", light"), .systemFont(ofSize: 11, weight: .semibold), NSColor(white: 0.25, alpha: 1), x: x, midY: 16)
        let box = NSBezierPath(roundedRect: NSRect(x: x, y: 32, width: menuW, height: menuHeight(m)), xRadius: 11, yRadius: 11)
        (dark ? NSColor(white: 0.17, alpha: 1) : NSColor(white: 0.985, alpha: 1)).setFill(); box.fill()
        NSColor.separatorColor.setStroke(); box.stroke()
        var y = 32 + pad
        // Same text column for every command row, so an icon never shifts one row only.
        for row in m.rows {
            if row.sep == true {
                NSColor.separatorColor.setFill()
                NSRect(x: x + 14, y: y + sepH / 2, width: menuW - 28, height: 1).fill(); y += sepH; continue
            }
            let mid = y + rowH / 2, hasIcon = iconName(row) != nil
            let font = fontFor(row)
            var color = NSColor.labelColor
            if row.style == "status" { color = .tertiaryLabelColor }
            if row.style == "error" { color = .systemRed }
            if row.style == "error-dim" { color = NSColor.systemRed.withAlphaComponent(0.35) }
            if let icon = iconName(row) {
                guard let base = NSImage(systemSymbolName: icon, accessibilityDescription: nil),
                      let img = base.withSymbolConfiguration(.init(pointSize: size, weight: .regular).applying(.init(paletteColors: [color])))
                else { print("FAIL: no such symbol \(icon)"); exit(1) }
                img.draw(in: NSRect(x: x + 22 - img.size.width / 2, y: mid - img.size.height / 2, width: img.size.width, height: img.size.height),
                         from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            text(row.text ?? "", font, color, x: x + (hasIcon ? 36 : 14), midY: mid)
            if let k = row.key { text("⌘ " + k, .menuFont(ofSize: 0), .tertiaryLabelColor, x: x + menuW - 14, midY: mid, right: true) }
            y += rowH
        }
    }
}

let w = gap + CGFloat(menus.count * 2) * (menuW + gap), h = 32 + menus.map(menuHeight).max()! + 24
let v = Canvas(frame: NSRect(x: 0, y: 0, width: w, height: h))
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w) * 2, pixelsHigh: Int(h) * 2, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = v.bounds.size
v.cacheDisplay(in: v.bounds, to: rep)
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
print("wrote \(args[2])")
