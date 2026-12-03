import Flutter
import UIKit
#if canImport(WidgetKit)
import WidgetKit
#endif

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let controller = window?.rootViewController as? FlutterViewController {
      AgentMethodChannelBridge.shared.register(with: controller.binaryMessenger)
      registerIosPythonEnvChannel(with: controller)
      registerWidgetSnapshotChannel(with: controller)
    }
    if let launchUrl = launchOptions?[.url] as? URL {
      _ = AgentMethodChannelBridge.shared.handleIncomingUrl(launchUrl)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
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
