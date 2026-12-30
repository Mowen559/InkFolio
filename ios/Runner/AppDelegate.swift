import Darwin
import Flutter
import UIKit
#if canImport(WidgetKit)
import WidgetKit
#endif

@main
@objc class AppDelegate: FlutterAppDelegate {
  private var preferredOrientationMask: UIInterfaceOrientationMask = .allButUpsideDown
  private var windowChannelRegistered = false

  override func application(
    _ application: UIApplication,
    supportedInterfaceOrientationsFor window: UIWindow?
  ) -> UIInterfaceOrientationMask {
    return preferredOrientationMask
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    preferredOrientationMask = UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
    GeneratedPluginRegistrant.register(with: self)
    if let controller = findFlutterViewController(from: window?.rootViewController) {
      AgentMethodChannelBridge.shared.register(with: controller.binaryMessenger)
      IosNodeHostBridge.shared.register(with: controller.binaryMessenger)
      IosDirectoryPickerBridge.shared.register(with: controller.binaryMessenger)
      registerIosPythonEnvChannel(with: controller)
      registerWidgetSnapshotChannel(with: controller)
      registerWindowOrientationChannel(with: controller)
    }
    if let launchUrl = launchOptions?[.url] as? URL {
      _ = AgentMethodChannelBridge.shared.handleIncomingUrl(launchUrl)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func applicationDidEnterBackground(_ application: UIApplication) {
    super.applicationDidEnterBackground(application)
    // Optional iOS Zero JVM hook: resolved dynamically so default builds without XCFramework still link.
    if let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "TVAppleRuntimeTrimIfStarted") {
      typealias TrimFn = @convention(c) (UnsafePointer<CChar>?) -> Void
      let trim = unsafeBitCast(sym, to: TrimFn.self)
      if let resPath = Bundle.main.resourcePath {
        resPath.withCString { trim($0) }
      }
    }
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if AgentMethodChannelBridge.shared.handleIncomingUrl(url) {
      return true
    }
    return super.application(app, open: url, options: options)
  }

  private func registerIosPythonEnvChannel(with controller: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "deepcloud/ios_python_env",
      binaryMessenger: controller.binaryMessenger
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "prepareEnv" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let args = call.arguments as? [String: Any]
      let workingDir = (args?["workingDir"] as? String) ?? ""
      guard let bundlePath = Self.locatePythonBundlePath() else {
        result(nil)
        return
      }
      var pathEntries: [String] = []
      if !workingDir.isEmpty {
        pathEntries.append(workingDir)
      }
      let fm = FileManager.default
      let candidates = [
        "\(bundlePath)/site-packages",
        "\(bundlePath)/stdlib",
        "\(bundlePath)/stdlib/lib-dynload",
        bundlePath
      ]
      for dir in candidates where fm.fileExists(atPath: dir) {
        pathEntries.append(dir)
      }
      setenv("PYTHONDONTWRITEBYTECODE", "1", 1)
      setenv("PYTHONNOUSERSITE", "1", 1)
      setenv("PYTHONUNBUFFERED", "1", 1)
      setenv("LC_CTYPE", "UTF-8", 1)
      setenv("PYTHONHOME", bundlePath, 1)
      setenv("PYTHONPATH", pathEntries.joined(separator: ":"), 1)
      result(bundlePath)
    }
  }

  private func registerWidgetSnapshotChannel(with controller: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "com.deepcloud.mobile/widget_snapshot",
      binaryMessenger: controller.binaryMessenger
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "syncSnapshot",
            let args = call.arguments as? [String: Any],
            let payload = args["payload"] as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      if let defaults = UserDefaults(suiteName: "group.com.deepcloud.mobile") {
        defaults.set(payload, forKey: "deepcloud_widget_snapshot_v1")
      }
      #if canImport(WidgetKit)
      if #available(iOS 14.0, *) {
        WidgetCenter.shared.reloadAllTimelines()
      }
      #endif
      result(true)
    }
  }

  private func registerWindowOrientationChannel(with controller: FlutterViewController) {
    guard !windowChannelRegistered else { return }
    windowChannelRegistered = true
    let channel = FlutterMethodChannel(
      name: "deepcloud/window",
      binaryMessenger: controller.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self, weak controller] call, result in
      guard let self = self else {
        result(["requested": false, "rotated": false])
        return
      }
      switch call.method {
      case "setOrientation", "setFullscreen":
        let args = call.arguments as? [String: Any]
        let rawOrientations = args?["orientations"] as? [String]
        let fullscreen = args?["fullscreen"] as? Bool
        let mask = Self.parseOrientationMask(rawOrientations, fullscreen: fullscreen)
        self.applyOrientationMask(mask, controller: controller, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func applyOrientationMask(
    _ mask: UIInterfaceOrientationMask,
    controller: UIViewController?,
    result: @escaping FlutterResult
  ) {
    preferredOrientationMask = mask
    let scene = resolveActiveWindowScene(from: controller)
    let topVC = resolveTopViewController(from: scene, fallback: controller)
    let rootVC = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
      ?? window?.rootViewController
      ?? controller

    if #available(iOS 16.0, *) {
      topVC?.setNeedsUpdateOfSupportedInterfaceOrientations()
      if rootVC !== topVC {
        rootVC?.setNeedsUpdateOfSupportedInterfaceOrientations()
      }
      if let nav = topVC?.navigationController {
        nav.setNeedsUpdateOfSupportedInterfaceOrientations()
      }
      guard let activeScene = scene else {
        applyLegacyOrientationFallback(mask: mask)
        result(["requested": true, "rotated": false, "reason": "no_window_scene"])
        return
      }
      let prefs = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: mask)
      var finished = false
      let reply: ([String: Any]) -> Void = { payload in
        DispatchQueue.main.async {
          guard !finished else { return }
          finished = true
          result(payload)
        }
      }
      activeScene.requestGeometryUpdate(prefs) { [weak self] error in
        DispatchQueue.main.async {
          self?.applyLegacyOrientationFallback(mask: mask)
        }
        reply([
          "requested": true,
          "rotated": false,
          "error": error.localizedDescription
        ])
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self, weak activeScene] in
        guard !finished else { return }
        guard let self = self, let currentScene = activeScene else {
          reply(["requested": true, "rotated": false])
          return
        }
        if Self.mask(mask, contains: currentScene.interfaceOrientation) {
          reply(["requested": true, "rotated": true])
          return
        }
        self.applyLegacyOrientationFallback(mask: mask)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { [weak currentScene] in
          let rotated = currentScene.map { Self.mask(mask, contains: $0.interfaceOrientation) } ?? false
          reply(["requested": true, "rotated": rotated])
        }
      }
      return
    }

    applyLegacyOrientationFallback(mask: mask)
    result(["requested": true, "rotated": true, "mode": "legacy"])
  }

  private func applyLegacyOrientationFallback(mask: UIInterfaceOrientationMask) {
    let target: UIInterfaceOrientation
    if (mask.contains(.landscapeLeft) || mask.contains(.landscapeRight)),
       !mask.contains(.portrait),
       !mask.contains(.portraitUpsideDown) {
      let deviceOrient = UIDevice.current.orientation
      if deviceOrient == .landscapeRight && mask.contains(.landscapeLeft) {
        target = .landscapeLeft
      } else {
        target = mask.contains(.landscapeRight) ? .landscapeRight : .landscapeLeft
      }
    } else if mask.contains(.portrait) {
      target = .portrait
    } else if mask.contains(.landscapeRight) {
      target = .landscapeRight
    } else if mask.contains(.landscapeLeft) {
      target = .landscapeLeft
    } else {
      return
    }
    UIDevice.current.setValue(target.rawValue, forKey: "orientation")
    UIViewController.attemptRotationToDeviceOrientation()
  }

  private func findFlutterViewController(from root: UIViewController?) -> FlutterViewController? {
    guard let root = root else { return nil }
    if let flutterVC = root as? FlutterViewController { return flutterVC }
    if let nav = root as? UINavigationController,
       let found = findFlutterViewController(from: nav.visibleViewController) { return found }
    if let tab = root as? UITabBarController,
       let found = findFlutterViewController(from: tab.selectedViewController) { return found }
    if let presented = root.presentedViewController,
       let found = findFlutterViewController(from: presented) { return found }
    for child in root.children {
      if let found = findFlutterViewController(from: child) { return found }
    }
    return nil
  }

  private func resolveActiveWindowScene(from controller: UIViewController?) -> UIWindowScene? {
    if let scene = controller?.view.window?.windowScene { return scene }
    if let scene = window?.windowScene { return scene }
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    if let active = scenes.first(where: { $0.activationState == .foregroundActive }) { return active }
    return scenes.first
  }

  private func resolveTopViewController(
    from scene: UIWindowScene?,
    fallback: UIViewController?
  ) -> UIViewController? {
    var current = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
      ?? window?.rootViewController
      ?? fallback
    while let next = current?.presentedViewController {
      current = next
    }
    if let nav = current as? UINavigationController {
      current = nav.visibleViewController ?? nav
    } else if let tab = current as? UITabBarController {
      current = tab.selectedViewController ?? tab
    }
    return current
  }

  private static func parseOrientationMask(
    _ raw: [String]?,
    fullscreen: Bool?
  ) -> UIInterfaceOrientationMask {
    var mask: UIInterfaceOrientationMask = []
    for item in raw ?? [] {
      switch item {
      case "portraitUp": mask.insert(.portrait)
      case "portraitDown": mask.insert(.portraitUpsideDown)
      case "landscapeLeft": mask.insert(.landscapeLeft)
      case "landscapeRight": mask.insert(.landscapeRight)
      default: break
      }
    }
    if !mask.isEmpty { return mask }
    if let fullscreen = fullscreen {
      if fullscreen { return .landscape }
      return UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
    }
    return UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
  }

  private static func mask(
    _ mask: UIInterfaceOrientationMask,
    contains orientation: UIInterfaceOrientation
  ) -> Bool {
    switch orientation {
    case .portrait: return mask.contains(.portrait)
    case .portraitUpsideDown: return mask.contains(.portraitUpsideDown)
    case .landscapeLeft: return mask.contains(.landscapeLeft)
    case .landscapeRight: return mask.contains(.landscapeRight)
    default: return false
    }
  }

  private static func locatePythonBundlePath() -> String? {
    var searchRoots: [URL] = []
    if let mainRes = Bundle.main.resourceURL {
      searchRoots.append(mainRes)
    }
    searchRoots.append(Bundle.main.bundleURL)
    if let frameworksUrl = Bundle.main.privateFrameworksURL {
      searchRoots.append(frameworksUrl.appendingPathComponent("serious_python_darwin.framework"))
    }
    for fw in Bundle.allFrameworks {
      if let res = fw.resourceURL {
        searchRoots.append(res)
      }
      searchRoots.append(fw.bundleURL)
    }
    let fm = FileManager.default
    for root in searchRoots {
      let candidate = root.appendingPathComponent("python.bundle")
      if fm.fileExists(atPath: candidate.path) {
        return candidate.path
      }
    }
    return nil
  }
}
