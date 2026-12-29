import Darwin
import Flutter
import Foundation

/// iOS 自签构建可选 NodeMobile 运行时桥接（`deepcloud/ios_node`）
///
/// 通过 `dlsym` 动态解析 `node_start` 符号，默认关闭 `include_ios_node` 的常规包
/// 不会引入任何静态框架依赖或编译/链接错误，且 `isAvailable` 准确返回 `false`。
final class IosNodeHostBridge {
  static let shared = IosNodeHostBridge()
  private var started = false
  private var nodeHandle: UnsafeMutableRawPointer?
  private let lock = NSLock()

  private typealias NodeStartFn = @convention(c) (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32

  var isAvailable: Bool {
    return resolveNodeStartSymbol() != nil
  }

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "deepcloud/ios_node", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func resolveNodeStartSymbol() -> NodeStartFn? {
    let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
    if let sym = dlsym(rtldDefault, "node_start") {
      return unsafeBitCast(sym, to: NodeStartFn.self)
    }
    lock.lock()
    defer { lock.unlock() }
    if nodeHandle == nil,
       let fwUrl = Bundle.main.privateFrameworksURL?
         .appendingPathComponent("NodeMobile.framework/NodeMobile"),
       FileManager.default.fileExists(atPath: fwUrl.path) {
      nodeHandle = dlopen(fwUrl.path, RTLD_NOW | RTLD_GLOBAL)
    }
    if let handle = nodeHandle, let sym = dlsym(handle, "node_start") {
      return unsafeBitCast(sym, to: NodeStartFn.self)
    }
    return nil
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "probe":
      result([
        "available": isAvailable,
        "started": started,
        "platform": "ios",
        "tier": isAvailable ? "L2" : "L0/L3",
      ])
    case "start":
      guard let fn = resolveNodeStartSymbol() else {
        result([
          "ok": false,
          "error": "当前 iOS 包未打包 NodeMobile 运行时（include_ios_node=false）",
        ])
        return
      }
      let argsDict = call.arguments as? [String: Any] ?? [:]
      guard let argv = argsDict["args"] as? [String], !argv.isEmpty else {
        result(FlutterError(code: "INVALID_ARGS", message: "missing args", details: nil))
        return
      }
      lock.lock()
      if started {
        lock.unlock()
        result(["ok": true, "alreadyStarted": true])
        return
      }
      started = true
      lock.unlock()

      DispatchQueue.global(qos: .userInitiated).async {
        var cStrings: [UnsafeMutablePointer<CChar>?] = argv.map { strdup($0) }
        cStrings.append(nil)
        _ = cStrings.withUnsafeMutableBufferPointer { buf in
          fn(Int32(argv.count), buf.baseAddress)
        }
        for ptr in cStrings {
          if let ptr = ptr { free(ptr) }
        }
      }
      result(["ok": true])
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
