import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    // First launch opens at 1200x800, centred. macOS remembers the
    // window's place and size after that.
    self.minSize = NSSize(width: 420, height: 560)
    self.setContentSize(NSSize(width: 1200, height: 800))
    self.center()
    self.setFrameAutosaveName("SocketAgentMainWindow")
    self.title = "SocketAgent"
    self.delegate = self

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }

  // The red close button hides the window, like the Windows app's tray.
  // The app keeps its connections and notifications; clicking the Dock
  // icon brings the window back, and Quit (Cmd+Q) exits.
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    self.orderOut(nil)
    return false
  }
}
