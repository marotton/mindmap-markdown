import SwiftUI

@main
struct MindmapMarkdownApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() { LaunchUntitledGuard.install() }

    var body: some Scene {
        DocumentGroup(newDocument: { MindMapDocument() }) { file in
            ContentView(document: file.document)
                .frame(minWidth: 720, minHeight: 480)
        }
        .defaultSize(width: 1240, height: 820)
        .commands { MapMenu() }

        Settings { SettingsView() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Opening a .md from Finder at launch also makes SwiftUI create an empty "Untitled"
    /// document. LaunchUntitledGuard keeps its window from ever showing; as a safety net,
    /// once launch settles, close it if a real file is open and it's untouched.
    func applicationDidFinishLaunching(_ notification: Notification) {
        (UserDefaults.standard.string(forKey: "appearance").flatMap(Appearance.init) ?? .system).apply()
        CaptureHotKey.shared.update()
        AIServer.shared.update()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            let docs = NSDocumentController.shared.documents
            guard docs.contains(where: { $0.fileURL != nil }) else { return }
            for doc in docs where doc.fileURL == nil && !doc.isDocumentEdited { doc.close() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { AIServer.shared.stop() }
}
