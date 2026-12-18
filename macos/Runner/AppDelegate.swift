import Cocoa
import FlutterMacOS
import MediaPlayer

@main
class AppDelegate: FlutterAppDelegate {
  private var agentChannel: FlutterMethodChannel?
  private var pendingOpenFile: String?
  private var remoteConfigured = false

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
      case "updateMediaSession":
        if let args = call.arguments as? [String: Any] {
          self?.updateNowPlaying(args)
        }
        result(true)
      case "syncDynamicShortcuts":
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    configureRemoteCommands()
  }

  private func configureRemoteCommands() {
    guard !remoteConfigured else { return }
    remoteConfigured = true
    let center = MPRemoteCommandCenter.shared()
    center.playCommand.isEnabled = true
    center.playCommand.addTarget { [weak self] _ in
      self?.sendMediaCommand("play")
      return .success
    }
    center.pauseCommand.isEnabled = true
    center.pauseCommand.addTarget { [weak self] _ in
      self?.sendMediaCommand("pause")
      return .success
    }
    center.togglePlayPauseCommand.isEnabled = true
    center.togglePlayPauseCommand.addTarget { [weak self] _ in
      self?.sendMediaCommand("play")
      return .success
    }
    center.nextTrackCommand.isEnabled = true
    center.nextTrackCommand.addTarget { [weak self] _ in
      self?.sendMediaCommand("next")
      return .success
    }
    center.previousTrackCommand.isEnabled = true
    center.previousTrackCommand.addTarget { [weak self] _ in
      self?.sendMediaCommand("prev")
      return .success
    }
  }

  private func sendMediaCommand(_ command: String) {
    DispatchQueue.main.async { [weak self] in
      self?.agentChannel?.invokeMethod("onMediaCommand", arguments: ["command": command])
    }
  }

  private func updateNowPlaying(_ args: [String: Any]) {
    let title = (args["title"] as? String) ?? ""
    let subtitle = (args["subtitle"] as? String) ?? ""
    let isPlaying = (args["isPlaying"] as? Bool) ?? false
    let posSec = ((args["positionMs"] as? NSNumber)?.doubleValue ?? 0) / 1000.0
    let durSec = ((args["durationMs"] as? NSNumber)?.doubleValue ?? 0) / 1000.0

    let info: [String: Any] = [
      MPMediaItemPropertyTitle: title,
      MPMediaItemPropertyArtist: subtitle,
      MPMediaItemPropertyPlaybackDuration: durSec,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: posSec,
      MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
    ]
    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = info
    if #available(macOS 10.12.2, *) {
      center.playbackState = isPlaying ? .playing : .paused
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
