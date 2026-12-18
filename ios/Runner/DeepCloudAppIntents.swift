import Flutter
import Foundation
import UIKit

#if canImport(AVFoundation)
import AVFoundation
#endif

#if canImport(MediaPlayer)
import MediaPlayer
#endif

#if canImport(AppIntents)
import AppIntents
#endif

#if canImport(CoreSpotlight)
import CoreSpotlight
#endif

/// iOS 原生智能体信道桥梁：转发 URL Scheme、App Intents 与 CoreSpotlight 索引
final class AgentMethodChannelBridge {
  static let shared = AgentMethodChannelBridge()
  static let channelName = "deepcloud/agent"

  private var channel: FlutterMethodChannel?
  private var pendingDeepLink: String?
  private var pendingOpenFile: String?
  private var remoteCommandsRegistered = false
  private var audioSessionActivated = false

  private init() {}

  func register(with messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    channel = ch
    ch.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "consumePendingDeepLink":
        let uri = self?.pendingDeepLink
        self?.pendingDeepLink = nil
        result(uri)
      case "consumePendingOpenFile":
        let filePath = self?.pendingOpenFile
        self?.pendingOpenFile = nil
        result(filePath)
      case "syncDynamicShortcuts":
        if let args = call.arguments as? [String: Any],
           let shortcuts = args["shortcuts"] as? [[String: String]] {
          self?.syncSpotlightItems(shortcuts)
        }
        result(true)
      case "updateMediaSession":
        if let args = call.arguments as? [String: Any] {
          self?.updateIosNowPlaying(args)
        }
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func activateAudioSessionIfNeeded() {
    #if canImport(AVFoundation)
    guard !audioSessionActivated else { return }
    audioSessionActivated = true
    let session = AVAudioSession.sharedInstance()
    try? session.setCategory(.playback, mode: .default, options: [])
    try? session.setActive(true)
    #endif
  }

  private func registerRemoteCommandsIfNeeded() {
    #if canImport(MediaPlayer)
    guard !remoteCommandsRegistered else { return }
    remoteCommandsRegistered = true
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
    center.changePlaybackPositionCommand.isEnabled = true
    center.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
      self?.sendMediaCommand("seekTo", extra: ["positionMs": Int(posEvent.positionTime * 1000.0)])
      return .success
    }
    #endif
  }

  private func sendMediaCommand(_ command: String, extra: [String: Any] = [:]) {
    var payload: [String: Any] = ["command": command]
    for (k, v) in extra { payload[k] = v }
    DispatchQueue.main.async { [weak self] in
      self?.channel?.invokeMethod("onMediaCommand", arguments: payload)
    }
  }

  private func updateIosNowPlaying(_ args: [String: Any]) {
    activateAudioSessionIfNeeded()
    registerRemoteCommandsIfNeeded()
    #if canImport(MediaPlayer)
    let title = (args["title"] as? String) ?? ""
    let subtitle = (args["subtitle"] as? String) ?? ""
    let isPlaying = (args["isPlaying"] as? Bool) ?? false
    let posSec = ((args["positionMs"] as? NSNumber)?.doubleValue ?? 0) / 1000.0
    let durSec = ((args["durationMs"] as? NSNumber)?.doubleValue ?? 0) / 1000.0
    MPNowPlayingInfoCenter.default().nowPlayingInfo = [
      MPMediaItemPropertyTitle: title,
      MPMediaItemPropertyArtist: subtitle,
      MPMediaItemPropertyPlaybackDuration: max(0.0, durSec),
      MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0.0, posSec),
      MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
    ]
    #endif
  }

  func handleIncomingUrl(_ url: URL) -> Bool {
    if url.isFileURL {
      return handleIncomingFileUrl(url)
    }
    guard url.scheme == "deepcloud", url.host == "agent" else { return false }
    if let ch = channel {
      DispatchQueue.main.async {
        ch.invokeMethod("onDeepLink", arguments: url.absoluteString)
      }
    } else {
      pendingDeepLink = url.absoluteString
    }
    return true
  }

  private func handleIncomingFileUrl(_ url: URL) -> Bool {
    let scoped = url.startAccessingSecurityScopedResource()
    defer {
      if scoped { url.stopAccessingSecurityScopedResource() }
    }
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("incoming_files", isDirectory: true)
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let rawName = url.lastPathComponent.isEmpty ? "incoming.hkzip" : url.lastPathComponent
    let dest = dir.appendingPathComponent("\(UUID().uuidString)_\(rawName)")
    var resolvedPath = url.path
    do {
      if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
      try fm.copyItem(at: url, to: dest)
      resolvedPath = dest.path
    } catch {
      if !fm.fileExists(atPath: resolvedPath) { return false }
    }
    if let ch = channel {
      DispatchQueue.main.async {
        ch.invokeMethod("onOpenFile", arguments: resolvedPath)
      }
    } else {
      pendingOpenFile = resolvedPath
    }
    return true
  }

  func dispatchIntentTool(
    _ tool: String,
    args: [String: Any],
    completion: @escaping ([String: Any]?) -> Void
  ) {
    guard let ch = channel else {
      completion(nil)
      return
    }
    DispatchQueue.main.async {
      ch.invokeMethod("onAgentCall", arguments: [
        "tool": tool,
        "args": args,
        "channelMode": "interactive"
      ]) { response in
        completion(response as? [String: Any])
      }
    }
  }

  private func syncSpotlightItems(_ shortcuts: [[String: String]]) {
    #if canImport(CoreSpotlight)
    let searchableItems = shortcuts.compactMap { item -> CSSearchableItem? in
      guard let id = item["id"], let title = item["shortLabel"] else { return nil }
      let attrs = CSSearchableItemAttributeSet(contentType: .content)
      attrs.title = title
      attrs.contentDescription = item["longLabel"]
      return CSSearchableItem(uniqueIdentifier: id, domainIdentifier: "com.deepcloud.agent", attributeSet: attrs)
    }
    CSSearchableIndex.default().indexSearchableItems(searchableItems, completionHandler: nil)
    #endif
  }
}

#if canImport(AppIntents)
@available(iOS 16.0, *)
struct DeepCloudSearchIntent: AppIntent {
  static var title: LocalizedStringResource = "在海阔视界中搜索"
  static var openAppWhenRun: Bool = true

  @Parameter(title: "关键词")
  var keyword: String

  @Parameter(title: "小程序名称")
  var ruleTitle: String?

  func perform() async throws -> some IntentResult {
    await withCheckedContinuation { continuation in
      var args: [String: Any] = ["keyword": keyword]
      if let ruleTitle { args["ruleTitle"] = ruleTitle }
      AgentMethodChannelBridge.shared.dispatchIntentTool("open_search", args: args) { _ in
        continuation.resume()
      }
    }
    return .result()
  }
}

@available(iOS 16.0, *)
struct DeepCloudSwitchRuleIntent: AppIntent {
  static var title: LocalizedStringResource = "切换海阔小程序"
  static var openAppWhenRun: Bool = true

  @Parameter(title: "小程序名称")
  var name: String

  func perform() async throws -> some IntentResult {
    await withCheckedContinuation { continuation in
      AgentMethodChannelBridge.shared.dispatchIntentTool("switch_rule", args: ["name": name]) { _ in
        continuation.resume()
      }
    }
    return .result()
  }
}

@available(iOS 16.0, *)
struct DeepCloudResumeHistoryIntent: AppIntent {
  static var title: LocalizedStringResource = "从足迹续播剧集"
  static var openAppWhenRun: Bool = true

  @Parameter(title: "剧集名称")
  var mediaTitle: String?

  func perform() async throws -> some IntentResult {
    await withCheckedContinuation { continuation in
      var args: [String: Any] = [:]
      if let mediaTitle { args["title"] = mediaTitle }
      AgentMethodChannelBridge.shared.dispatchIntentTool("resume_history", args: args) { _ in
        continuation.resume()
      }
    }
    return .result()
  }
}

@available(iOS 16.0, *)
struct DeepCloudPlayEpisodeIntent: AppIntent {
  static var title: LocalizedStringResource = "播放指定剧集"
  static var openAppWhenRun: Bool = true

  @Parameter(title: "集数")
  var episode: String

  func perform() async throws -> some IntentResult {
    await withCheckedContinuation { continuation in
      AgentMethodChannelBridge.shared.dispatchIntentTool("play_episode", args: ["ep": episode]) { _ in
        continuation.resume()
      }
    }
    return .result()
  }
}

@available(iOS 16.0, *)
struct DeepCloudShortcutsProvider: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: DeepCloudSearchIntent(),
      phrases: ["在\(.applicationName)中搜索", "用\(.applicationName)搜一下"]
    )
    AppShortcut(
      intent: DeepCloudResumeHistoryIntent(),
      phrases: ["用\(.applicationName)继续看", "在\(.applicationName)回播足迹"]
    )
  }
}
#endif
