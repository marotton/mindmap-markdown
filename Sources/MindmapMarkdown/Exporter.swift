import SwiftUI
import UniformTypeIdentifiers

/// Writes a map in other formats.
enum Exporter {
    enum Format: String, CaseIterable {
        case png, pdf, opml
        var type: UTType { self == .png ? .png : self == .pdf ? .pdf : UTType(filenameExtension: "opml") ?? .xml }
        var label: String { rawValue.uppercased() }
    }

    static func opml(_ root: MindNode) -> String {
        var lines = ["<?xml version=\"1.0\" encoding=\"UTF-8\"?>", "<opml version=\"2.0\">",
                     "  <head><title>\(escape(root.label))</title></head>", "  <body>"]
        func add(_ n: MindNode, _ depth: Int) {
            let indent = String(repeating: "  ", count: depth)
            // `_status` is how OmniOutliner and others mark tasks in OPML.
            let status = n.isDone.map { " _status=\"\($0 ? "checked" : "unchecked")\"" } ?? ""
            let note = n.note.isEmpty ? "" : " _note=\"\(escape(n.note))\""
            let open = "\(indent)<outline text=\"\(escape(n.label))\"\(status)\(note)"
            if n.children.isEmpty { lines.append(open + "/>"); return }
            lines.append(open + ">")
            n.children.forEach { add($0, depth + 1) }
            lines.append(indent + "</outline>")
        }
        add(root, 2)
        lines += ["  </body>", "</opml>"]
        return lines.joined(separator: "\n") + "\n"
    }

    private static func escape(_ s: String) -> String {
        let allowed = s.unicodeScalars.filter { $0.value >= 0x20 || $0 == "\t" || $0 == "\n" }
        return String(String.UnicodeScalarView(allowed))
            .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "\n", with: "&#10;")
    }

    @MainActor static func data(_ format: Format, document root: MindNode, layout: MindLayout, theme: Theme) -> Data? {
        if format == .opml { return Data(opml(root).utf8) }
        let content = MapCanvas(layout: layout, theme: theme)
            .background(LinearGradient(colors: theme.background, startPoint: .top, endPoint: .bottom))
            .environment(\.colorScheme, theme.isDark ? .dark : .light)
        let renderer = ImageRenderer(content: content)
        if format == .png {
            renderer.scale = 2
            return renderer.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
        }
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: layout.size)
        guard let consumer = CGDataConsumer(data: data), let pdf = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        renderer.render { _, draw in
            pdf.beginPDFPage(nil)
            draw(pdf)
            pdf.endPDFPage()
            pdf.closePDF()
        }
        return data.length > 0 ? data as Data : nil
    }
}
