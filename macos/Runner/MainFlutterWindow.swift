import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var windowChannel: FlutterMethodChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    (NSApp.delegate as? AppDelegate)?.registerAgentChannel(
      with: flutterViewController.engine.binaryMessenger
    )

    windowChannel = FlutterMethodChannel(
      name: "deepcloud/window",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    windowChannel?.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(false)
        return
      }
      switch call.method {
      case "minimize":
        self.miniaturize(nil)
        result(true)
      case "maximize":
        self.zoom(nil)
        result(self.isZoomed)
      case "isMaximized":
        result(self.isZoomed)
      case "close":
        self.close()
        result(true)
      case "setFullscreen":
        let args = call.arguments as? [String: Any]
        let fullscreen = (args?["fullscreen"] as? Bool) ?? false
        let isFull = self.styleMask.contains(.fullScreen)
        if fullscreen != isFull {
          self.toggleFullScreen(nil)
        }
        result(self.styleMask.contains(.fullScreen))
      case "isFullscreen":
        result(self.styleMask.contains(.fullScreen))
      case "setAlwaysOnTop":
        let args = call.arguments as? [String: Any]
        let alwaysOnTop = (args?["alwaysOnTop"] as? Bool) ?? false
        self.level = alwaysOnTop ? .floating : .normal
        result(alwaysOnTop)
      case "getWindowBounds":
        let f = self.frame
        result([
          "x": Int(f.origin.x),
          "y": Int(f.origin.y),
          "width": Int(f.size.width),
          "height": Int(f.size.height),
        ])
      case "setWindowBounds":
        guard let args = call.arguments as? [String: Any] else {
          result(false)
          return
        }
        var f = self.frame
        let w = CGFloat((args["width"] as? NSNumber)?.doubleValue ?? Double(f.size.width))
        let h = CGFloat((args["height"] as? NSNumber)?.doubleValue ?? Double(f.size.height))
        let x = CGFloat((args["x"] as? NSNumber)?.doubleValue ?? Double(f.origin.x))
        let y = CGFloat((args["y"] as? NSNumber)?.doubleValue ?? Double(f.origin.y))
        f.size = NSSize(width: max(320, w), height: max(420, h))
        f.origin = NSPoint(x: x, y: y)
        if let visible = self.screen?.visibleFrame {
          f.size.width = min(f.size.width, visible.width)
          f.size.height = min(f.size.height, visible.height)
          f.origin.x = max(visible.minX, min(f.origin.x, visible.maxX - f.size.width))
          f.origin.y = max(visible.minY, min(f.origin.y, visible.maxY - f.size.height))
        }
        self.setFrame(f, display: true, animate: true)
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }
}
