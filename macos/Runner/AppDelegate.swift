import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var agentChannel: FlutterMethodChannel?
  private var pendingOpenFile: String?

  func registerAgentChannel(with messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "deepcloud/agent", binaryMessenger: messenger)
    agentChannel = ch
    ch.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "consumePendingDeepLink":
        result(nil)
      case "consumePendingOpenFile":
        let path = self?.pendingOpenFile
        self?.pendingOpenFile = nil
        result(path)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func dispatchOpenFile(_ filename: String) {
    let trimmed = filename.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    if let ch = agentChannel {
      DispatchQueue.main.async {
        ch.invokeMethod("onOpenFile", arguments: trimmed)
      }
    } else {
      pendingOpenFile = trimmed
    }
  }

  override func application(_ sender: NSApplication, openFile filename: String) -> Bool {
    dispatchOpenFile(filename)
    return true
  }

  override func application(_ sender: NSApplication, openFiles filenames: [String]) {
    if let first = filenames.first {
      dispatchOpenFile(first)
    }
    sender.reply(toOpenOrPrint: .success)
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }
}
