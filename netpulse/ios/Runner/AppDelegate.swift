import CoreLocation
import Flutter
import Network
import NetworkExtension
import UIKit

/// iOS native bridge for NetPulse (iOS 15+), App Store compliant:
///  * wifiLink  : NEHotspotNetwork.fetchCurrent (SSID/BSSID only; needs the
///                "Access Wi-Fi Information" entitlement + location permission).
///                iOS exposes no RSSI, PHY rate, channel or scan results to
///                regular apps (NEHotspotHelper is a restricted entitlement).
///  * netInfo   : getifaddrs (en0 address) + NWPathMonitor (interface type).
///  * applyDns  : NEDNSSettingsManager DNS-over-HTTPS profile (entitlement
///                "DNS Settings"); the user switches it on in Settings.
@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, CLLocationManagerDelegate {
  private let location = CLLocationManager()
  private var pendingPermission: FlutterResult?
  private let monitor = Network.NWPathMonitor()
  private var path: Network.NWPath?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    monitor.pathUpdateHandler = { [weak self] (p: Network.NWPath) in self?.path = p }
    monitor.start(queue: DispatchQueue(label: "netpulse.path"))
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "NetPulseNative")!
    let channel = FlutterMethodChannel(name: "netpulse/native", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "ensurePermissions": self.ensurePermissions(result)
      case "wifiLink": self.wifiLink(result)
      case "scan": result([])
      case "netInfo": result(self.netInfo())
      case "applyDns": self.applyDns(args, result)
      case "clearDns": self.clearDns(result)
      case "openSettings":
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: permissions
  private func ensurePermissions(_ result: @escaping FlutterResult) {
    location.delegate = self
    switch location.authorizationStatus {
    case .notDetermined:
      pendingPermission = result
      location.requestWhenInUseAuthorization()
    case .authorizedWhenInUse, .authorizedAlways: result(true)
    default: result(false)
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    guard let r = pendingPermission, manager.authorizationStatus != .notDetermined else { return }
    pendingPermission = nil
    r(manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways)
  }

  // MARK: Wi-Fi
  private func wifiLink(_ result: @escaping FlutterResult) {
    NEHotspotNetwork.fetchCurrent { network in
      guard let n = network else { result(nil); return }
      // signalStrength is only populated for NEHotspotHelper clients; 0 otherwise.
      let pct = n.signalStrength > 0 ? Int(n.signalStrength * 100) : nil
      result(["ssid": n.ssid, "bssid": n.bssid.lowercased(), "signalPercent": pct as Any])
    }
  }

  // MARK: network
  private func netInfo() -> [String: Any?] {
    var ip: String?
    var mask: String?
    var ifaddr: UnsafeMutablePointer<ifaddrs>?
    if getifaddrs(&ifaddr) == 0, let first = ifaddr {
      for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
        let ifa = ptr.pointee
        guard ifa.ifa_addr.pointee.sa_family == UInt8(AF_INET), String(cString: ifa.ifa_name) == "en0" else { continue }
        ip = Self.addr(ifa.ifa_addr)
        mask = Self.addr(ifa.ifa_netmask)
      }
      freeifaddrs(ifaddr)
    }
    // iOS has no public routing-table API; the default gateway of a home LAN is
    // the first host of the subnet in the vast majority of cases. The Dart
    // side verifies it by fetching the router's web page / UPnP description.
    var gateway: String?
    if let ip = ip, let mask = mask {
      let a = ip.split(separator: ".").compactMap { UInt8($0) }
      let m = mask.split(separator: ".").compactMap { UInt8($0) }
      if a.count == 4, m.count == 4 {
        var net = zip(a, m).map { $0 & $1 }
        net[3] = net[3] &+ 1
        gateway = net.map(String.init).joined(separator: ".")
      }
    }
    var transport: String?
    if let p = path {
      transport = p.usesInterfaceType(Network.NWInterface.InterfaceType.wifi) ? "wifi" : p.usesInterfaceType(Network.NWInterface.InterfaceType.cellular) ? "cellular" :
        p.usesInterfaceType(Network.NWInterface.InterfaceType.wiredEthernet) ? "ethernet" : "other"
    }
    return ["gateway": gateway, "localIp": ip, "dnsServers": [String](), "interfaceName": "en0", "transport": transport]
  }

  private static func addr(_ sa: UnsafeMutablePointer<sockaddr>?) -> String? {
    guard let sa = sa else { return nil }
    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
    guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
    return String(cString: host)
  }

  // MARK: DNS (NEDNSSettingsManager, iOS 14+)
  private func applyDns(_ args: [String: Any], _ result: @escaping FlutterResult) {
    guard let primary = args["primary"] as? String else { result(FlutterError(code: "args", message: "primary missing", details: nil)); return }
    let servers = [primary, args["secondary"] as? String].compactMap { $0 }
    let manager = NEDNSSettingsManager.shared()
    manager.loadFromPreferences { error in
      if let error = error { result(FlutterError(code: "load", message: error.localizedDescription, details: nil)); return }
      if let doh = args["dohUrl"] as? String, let url = URL(string: doh) {
        let s = NEDNSOverHTTPSSettings(servers: servers)
        s.serverURL = url
        manager.dnsSettings = s
      } else if let dot = args["dotHost"] as? String {
        let s = NEDNSOverTLSSettings(servers: servers)
        s.serverName = dot
        manager.dnsSettings = s
      } else {
        manager.dnsSettings = NEDNSSettings(servers: servers)
      }
      manager.localizedDescription = "NetPulse fastest DNS"
      manager.saveToPreferences { error in
        if let error = error {
          result(FlutterError(code: "save", message: error.localizedDescription, details: nil))
        } else {
          result("Saved. Enable it in Settings > General > VPN & Device Management > DNS.")
        }
      }
    }
  }

  private func clearDns(_ result: @escaping FlutterResult) {
    let manager = NEDNSSettingsManager.shared()
    manager.loadFromPreferences { _ in
      manager.removeFromPreferences { _ in result(nil) }
    }
  }
}
