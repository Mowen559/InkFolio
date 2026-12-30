import Flutter
import Foundation
import UIKit
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// iOS 原生安全作用域目录选择器桥接（`deepcloud/ios_directory_picker`）
///
/// 解决 `file_picker` 在 iOS 目录选择（`dir`）模式下的三类根因缺陷：
/// 1. 改用现代 `UIDocumentPickerViewController(forOpeningContentTypes: [.folder])` 替代已废弃的 `init(documentTypes:in:)`；
/// 2. 选中后立即调用 `startAccessingSecurityScopedResource()` 并按 token 托管生命周期，确保 Dart 侧递归遍历与文件导入不触发 `EPERM`；
/// 3. 基于 `UIWindowScene` 定位顶层控制器并等待退场转场完成，严格单次回调 `FlutterResult` 杜绝 `multiple_request` 死锁。
final class IosDirectoryPickerBridge: NSObject,
  UIDocumentPickerDelegate,
  UIAdaptivePresentationControllerDelegate
{
  static let shared = IosDirectoryPickerBridge()
  static let channelName = "deepcloud/ios_directory_picker"

  private struct ScopedDirectoryEntry {
    let token: String
    let url: URL
    let active: Bool
  }

  private let maxActiveScopes = 16
  private var scopedEntries: [ScopedDirectoryEntry] = []
  private var pendingResult: FlutterResult?
  private weak var activePicker: UIDocumentPickerViewController?

  private override init() {
    super.init()
  }

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "pickDirectory":
      let args = call.arguments as? [String: Any]
      let initialDirectory = (args?["initialDirectory"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      DispatchQueue.main.async { [weak self] in
        self?.startPickDirectory(initialDirectory: initialDirectory, result: result)
      }
    case "releaseScope":
      let args = call.arguments as? [String: Any]
      let token = (args?["token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      DispatchQueue.main.async { [weak self] in
        let released = self?.releaseScope(token: token) ?? false
        result(released)
      }
    case "releaseAllScopes":
      DispatchQueue.main.async { [weak self] in
        self?.releaseAllScopes()
        result(true)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func startPickDirectory(initialDirectory: String?, result: @escaping FlutterResult) {
    // 清理可能残留的旧挂起回调，彻底避免 multiple_request 永久死锁
    if let stale = pendingResult {
      pendingResult = nil
      stale(nil)
    }
    if let oldPicker = activePicker {
      oldPicker.delegate = nil
      oldPicker.presentationController?.delegate = nil
      activePicker = nil
    }
    pendingResult = result

    let picker = buildDocumentPicker(initialDirectory: initialDirectory)
    picker.allowsMultipleSelection = false
    if #available(iOS 13.0, *) {
      picker.shouldShowFileExtensions = true
    }
    picker.delegate = self
    picker.presentationController?.delegate = self
    activePicker = picker

    presentWhenReady(picker, attempt: 0)
  }

  private func buildDocumentPicker(initialDirectory: String?) -> UIDocumentPickerViewController {
    let picker: UIDocumentPickerViewController
    #if canImport(UniformTypeIdentifiers)
    if #available(iOS 14.0, *) {
      picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.folder], asCopy: false)
    } else {
      picker = UIDocumentPickerViewController(documentTypes: ["public.folder"], in: .open)
    }
    #else
    picker = UIDocumentPickerViewController(documentTypes: ["public.folder"], in: .open)
    #endif

    if #available(iOS 13.0, *),
       let initial = initialDirectory,
       !initial.isEmpty,
       FileManager.default.fileExists(atPath: initial) {
      picker.directoryURL = URL(fileURLWithPath: initial, isDirectory: true)
    }
    return picker
  }

  private func presentWhenReady(_ picker: UIDocumentPickerViewController, attempt: Int) {
    guard pendingResult != nil, activePicker === picker else { return }
    guard let hostVC = resolveTopViewController() else {
      finish(value: FlutterError(
        code: "no_view_controller",
        message: "当前未找到可展示系统目录选择器的界面容器",
        details: nil
      ))
      return
    }

    if (hostVC.isBeingDismissed || hostVC.isBeingPresented || hostVC.transitionCoordinator != nil),
       attempt < 6 {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self, weak picker] in
        guard let self = self, let picker = picker else { return }
        self.presentWhenReady(picker, attempt: attempt + 1)
      }
      return
    }

    if let popover = picker.popoverPresentationController {
      popover.sourceView = hostVC.view
      popover.sourceRect = CGRect(
        x: hostVC.view.bounds.midX,
        y: hostVC.view.bounds.midY,
        width: 1,
        height: 1
      )
    }

    hostVC.present(picker, animated: true, completion: nil)
  }

  private func resolveTopViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
    let keyWindow = activeScene?.windows.first(where: { $0.isKeyWindow })
      ?? activeScene?.windows.first
      ?? UIApplication.shared.windows.first(where: { $0.isKeyWindow })
      ?? UIApplication.shared.windows.first

    var current = keyWindow?.rootViewController
    while let next = current?.presentedViewController {
      if next.isBeingDismissed { break }
      current = next
    }
    return current
  }

  private func finish(value: Any?) {
    guard let callback = pendingResult else { return }
    pendingResult = nil
    activePicker?.delegate = nil
    activePicker?.presentationController?.delegate = nil
    activePicker = nil
    callback(value)
  }

  private func trackScopedUrl(_ url: URL) -> (token: String, active: Bool) {
    let active = url.startAccessingSecurityScopedResource()
    let token = UUID().uuidString
    if scopedEntries.count >= maxActiveScopes {
      let oldest = scopedEntries.removeFirst()
      if oldest.active {
        oldest.url.stopAccessingSecurityScopedResource()
      }
    }
    scopedEntries.append(ScopedDirectoryEntry(token: token, url: url, active: active))
    return (token, active)
  }

  private func releaseScope(token: String) -> Bool {
    guard !token.isEmpty,
          let idx = scopedEntries.firstIndex(where: { $0.token == token }) else {
      return false
    }
    let entry = scopedEntries.remove(at: idx)
    if entry.active {
      entry.url.stopAccessingSecurityScopedResource()
    }
    return true
  }

  private func releaseAllScopes() {
    let all = scopedEntries
    scopedEntries.removeAll()
    for entry in all where entry.active {
      entry.url.stopAccessingSecurityScopedResource()
    }
  }

  // MARK: - UIDocumentPickerDelegate

  func documentPicker(
    _ controller: UIDocumentPickerViewController,
    didPickDocumentsAt urls: [URL]
  ) {
    guard let pickedUrl = urls.first else {
      finish(value: nil)
      return
    }
    let tracked = trackScopedUrl(pickedUrl)
    let rawPath = pickedUrl.path
    let normalizedPath = rawPath.count > 1 && rawPath.hasSuffix("/")
      ? String(rawPath.dropLast())
      : rawPath
    finish(value: [
      "path": normalizedPath,
      "token": tracked.token,
      "scoped": tracked.active,
    ])
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish(value: nil)
  }

  // MARK: - UIAdaptivePresentationControllerDelegate

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    finish(value: nil)
  }
}
