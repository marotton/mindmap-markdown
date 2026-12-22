import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Shows the Mermaid charts in a note. It only ever reads the file.
@MainActor final class MermaidViewer: NSObject, WKNavigationDelegate, NSWindowDelegate {
    private static var open: [MermaidViewer] = []

    let webView: WKWebView
    private let charts: [MermaidChart]
    private var appearanceWatch: NSKeyValueObservation?
    private(set) var isReady = false

    static func chooseFile() {
        let panel = NSOpenPanel()
        panel.message = "Choose a note or a Mermaid file. It is only read, never changed."
        panel.prompt = "View Charts"
        panel.allowedContentTypes = [.markdownText, .plainText] + MermaidChart.fileExtensions.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        show(url)
    }

    static func show(_ url: URL) {
        let alert = NSAlert()
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let charts = MermaidChart.find(in: text, fileExtension: url.pathExtension)
            if !charts.isEmpty { MermaidViewer(charts).showWindow(title: url.lastPathComponent); return }
            alert.messageText = "“\(url.lastPathComponent)” has no Mermaid charts."
            alert.informativeText = "Charts are code blocks that start with ```mermaid."
        } catch {
            NSLog("Mindmap Markdown: couldn't read charts: \(error.localizedDescription)")
            alert.messageText = "“\(url.lastPathComponent)” couldn’t be read."
            alert.informativeText = error.localizedDescription
        }
        alert.runModal()
    }

    init(_ charts: [MermaidChart]) {
        self.charts = charts
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        // The page itself may not run scripts. The library runs in the app's own script world.
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 760), configuration: config)
        super.init()
        webView.allowsMagnification = true
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.loadHTMLString(Self.page, baseURL: nil)
    }

    private func showWindow(title: String) {
        let window = NSWindow(contentRect: webView.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "\(title): \(charts.count) \(charts.count == 1 ? "chart" : "charts")"
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.contentView = webView
        window.delegate = self
        window.center()
        Self.open.append(self)
        appearanceWatch = webView.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in if self?.isReady == true { _ = try? await self?.draw() } }
        }
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        appearanceWatch = nil
        Self.open.removeAll { $0 === self }
    }

    // MARK: Drawing

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            do {
                let library = try String(contentsOf: resourceFolder("Mermaid").appendingPathComponent("mermaid.min.js"), encoding: .utf8)
                _ = try await webView.callAsyncJavaScript(library + "\n;globalThis.mermaid ??= mermaid; return true", contentWorld: .defaultClient)
                try await draw()
            } catch {
                NSLog("Mindmap Markdown: couldn't draw charts: \(error)")
                _ = try? await webView.callAsyncJavaScript("document.body.textContent = 'The charts could not be drawn.'", contentWorld: .defaultClient)
            }
            isReady = true
        }
    }

    /// Returns how many charts drew without an error.
    @discardableResult func draw() async throws -> Int {
        let dark = webView.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        // Chart text travels as data, never as part of the script.
        let list = charts.map { ["heading": $0.heading, "line": $0.line, "source": $0.source] as [String: Any] }
        let drawn = try await webView.callAsyncJavaScript(Self.script, arguments: ["charts": list, "dark": dark], contentWorld: .defaultClient)
        return drawn as? Int ?? 0
    }

    /// Nothing may leave the page: no links, no loads.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.navigationType == .other && action.request.url?.absoluteString == "about:blank" ? .allow : .cancel
    }

    private static let script = """
    mermaid.initialize({ startOnLoad: false, securityLevel: 'strict', theme: dark ? 'dark' : 'default' });
    const body = document.createElement('main');
    let drawn = 0;
    for (const [i, chart] of charts.entries()) {
      const section = document.createElement('section'), title = document.createElement('h2');
      title.textContent = chart.heading || (charts.length > 1 ? 'Chart ' + (i + 1) : '');
      section.append(title);
      try {
        const { svg } = await mermaid.render('chart-' + i, chart.source);
        const box = document.createElement('div');
        box.innerHTML = svg;
        section.append(box);
        drawn++;
      } catch (error) {
        const note = document.createElement('p'), source = document.createElement('pre');
        note.textContent = 'The chart on line ' + chart.line + ' has a mistake: ' + (error.message || error);
        source.textContent = chart.source;
        section.append(note, source);
      }
      body.append(section);
    }
    document.body.replaceChildren(body);
    return drawn;
    """

    private static let page = """
    <!doctype html><meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:">
    <style>
      :root { color-scheme: light dark; --bg: #fafaf8; --fg: #1b1c21; --muted: #5f616a; --line: #d8d8d2 }
      @media (prefers-color-scheme: dark) { :root { --bg: #191a1f; --fg: #f1f1ee; --muted: #a5a7b0; --line: #383a42 } }
      body { margin: 0; background: var(--bg); color: var(--fg); font: 14px/1.5 "Avenir Next", -apple-system, sans-serif }
      section { padding: 28px 32px; border-bottom: 1px solid var(--line) }
      section:last-child { border: 0 }
      h2 { font-size: 17px; font-weight: 600; margin: 0 0 16px } h2:empty { display: none }
      svg { max-width: 100%; height: auto; display: block; margin: auto }
      p { color: var(--muted); max-width: 70ch } pre { overflow-x: auto; font: 12.5px/1.5 ui-monospace, monospace }
    </style><body></body>
    """
}
