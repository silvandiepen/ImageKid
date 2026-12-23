import AppKit
import ImageKidKit
import SwiftUI

@main
struct ImageKidUpscaleApp: App {
    @StateObject private var model = CompanionBatchModel()
    @NSApplicationDelegateAdaptor(UpscaleAppDelegate.self) private var appDelegate

    var body: some Scene {
        // One window, because there is one queue: the model lives on the App.
        // Closing it must never be a dead end (App Review rejected 0.1.0 (4) for
        // that), so Window > ImageKid Upscale and the Dock icon bring it back.
        Window("ImageKid Upscale", id: Self.windowID) {
            ImageKidUpscaleView(model: model)
        }
        .defaultSize(width: 1_120, height: 760)
        .windowStyle(.hiddenTitleBar)
        .commands {
            UpscaleWindowCommands(windowID: Self.windowID)
            CommandGroup(replacing: .appInfo) {
                Button("About Upscale") {
                    AboutWindow.show(ImageKidSuiteAbout.info(for: .upscale))
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("Open Images...") {
                    model.openFiles()
                }
                .keyboardShortcut("o")
            }
            CommandGroup(after: .help) {
                Button("Upscale Support") {
                    NSWorkspace.shared.open(URL(string: "https://imagekid.hakobs.com/support")!)
                }
                Button("Privacy Policy") {
                    NSWorkspace.shared.open(URL(string: "https://imagekid.hakobs.com/privacy")!)
                }
            }
        }
    }

    static let windowID = "upscale"
}

/// Window > ImageKid Upscale brings the main window back after it was closed.
private struct UpscaleWindowCommands: Commands {
    let windowID: String

    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(before: .windowList) {
            Button("ImageKid Upscale") {
                openWindow(id: windowID)
            }
            .keyboardShortcut("0")
            Divider()
        }
    }
}

/// A lone `Window` scene quits the app when it closes, which would throw away a
/// batch that is still upscaling. The app stays open instead, and the window comes
/// back from the Window menu or a click on the Dock icon.
final class UpscaleAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
