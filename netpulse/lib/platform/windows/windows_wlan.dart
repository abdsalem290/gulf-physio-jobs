// Windows 10/11 Native Wi-Fi via the Win32 WLAN API (wlanapi.dll) over
// Dart FFI. Locale-independent (unlike parsing `netsh wlan` output, which is
// translated on Arabic, French... Windows).
//
//   WlanOpenHandle -> WlanEnumInterfaces -> WlanScan
//   WlanGetNetworkBssList  : every BSS with RSSI, centre frequency and IEs
//   WlanQueryInterface     : current connection (SSID, BSSID, PHY, rates, RSSI)
//
// Channel width is read from the beacon IEs (HT/VHT/HE Operation elements).

import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import '../../core/wifi/channel_analyzer.dart';

class WinWlanConnection {
  WinWlanConnection({
    required this.ssid,
    required this.bssid,
    required this.signalQuality,
    required this.rxRateMbps,
    required this.txRateMbps,
    required this.phy,
    this.rssi,
    this.frequencyMhz,
    this.channelWidthMhz,
    required this.interfaceDescription,
  });
  final String ssid;
  final String bssid;
  final int signalQuality; // 0..100
  final int rxRateMbps;
  final int txRateMbps;
  final String phy;
  final int? rssi;
  final int? frequencyMhz;
  final int? channelWidthMhz;
  final String interfaceDescription;
}

class WindowsWlan {
  /// Runs [body] with an open WLAN client handle and the first interface GUID.
  static T? _withInterface<T>(T? Function(HANDLE h, Pointer<GUID> guid, String desc) body) {
    final negotiated = calloc<Uint32>();
    final phClient = calloc<Pointer>();
    final ppList = calloc<Pointer<WLAN_INTERFACE_INFO_LIST>>();
    try {
      if (WlanOpenHandle(2, negotiated, phClient) != 0) return null;
      final h = HANDLE(phClient.value);
      try {
        if (WlanEnumInterfaces(h, ppList) != 0) return null;
        final list = ppList.value;
        try {
          if (list.ref.dwNumberOfItems == 0) return null;
          // WLAN_INTERFACE_INFO array starts after two DWORDs (8 bytes).
          final first = Pointer<WLAN_INTERFACE_INFO>.fromAddress(list.address + 8);
          return body(h, first.cast<GUID>(), first.ref.strInterfaceDescription);
        } finally {
          WlanFreeMemory(list);
        }
      } finally {
        WlanCloseHandle(h);
      }
    } finally {
      calloc.free(negotiated);
      calloc.free(phClient);
      calloc.free(ppList);
    }
  }

  /// Triggers a fresh scan (completes asynchronously in ~2-4 s).
  static void triggerScan() => _withInterface((h, g, _) => WlanScan(h, g, null, null));

  static List<AccessPoint> bssList({String? connectedBssid}) {
    return _withInterface((h, guid, _) {
          final pp = calloc<Pointer<WLAN_BSS_LIST>>();
          try {
            if (WlanGetNetworkBssList(h, guid, null, dot11_BSS_type_any, false, pp) != 0) return <AccessPoint>[];
            final list = pp.value;
            final out = <AccessPoint>[];
            try {
              final n = list.ref.dwNumberOfItems;
              final size = sizeOf<WLAN_BSS_ENTRY>();
              for (var i = 0; i < n; i++) {
                final addr = list.address + 8 + i * size;
                final e = Pointer<WLAN_BSS_ENTRY>.fromAddress(addr).ref;
                final ssid = _ssid(e.dot11Ssid);
                final bssid = _mac(e.dot11Bssid);
                final freq = e.ulChCenterFrequency ~/ 1000; // kHz -> MHz
                final (width, centre) = _widthFromIes(Pointer<Uint8>.fromAddress(addr + e.ulIeOffset), e.ulIeSize, freq);
                out.add(AccessPoint(
                  ssid: ssid,
                  bssid: bssid,
                  rssi: e.lRssi,
                  frequencyMhz: freq,
                  channelWidthMhz: width,
                  centerFrequencyMhz: centre,
                  isConnected: connectedBssid != null && bssid.toLowerCase() == connectedBssid.toLowerCase(),
                ));
              }
            } finally {
              WlanFreeMemory(list);
            }
            return out;
          } finally {
            calloc.free(pp);
          }
        }) ??
        <AccessPoint>[];
  }

  static WinWlanConnection? currentConnection() {
    return _withInterface((h, guid, desc) {
      final size = calloc<Uint32>();
      final data = calloc<Pointer>();
      try {
        if (WlanQueryInterface(h, guid, wlan_intf_opcode_current_connection, size, data, null) != 0) return null;
        final attrs = data.value.cast<WLAN_CONNECTION_ATTRIBUTES>().ref;
        final a = attrs.wlanAssociationAttributes;
        final bssid = _mac(a.dot11Bssid);
        final result = (
          ssid: _ssid(a.dot11Ssid),
          bssid: bssid,
          q: a.wlanSignalQuality,
          rx: a.ulRxRate ~/ 1000,
          tx: a.ulTxRate ~/ 1000,
          phy: _phyName(a.dot11PhyType),
        );
        WlanFreeMemory(data.value);

        int? rssi;
        if (WlanQueryInterface(h, guid, wlan_intf_opcode_rssi, size, data, null) == 0) {
          rssi = data.value.cast<Int32>().value;
          WlanFreeMemory(data.value);
        }
        return WinWlanConnection(
          ssid: result.ssid,
          bssid: result.bssid,
          signalQuality: result.q,
          rxRateMbps: result.rx,
          txRateMbps: result.tx,
          phy: result.phy,
          rssi: rssi,
          interfaceDescription: desc,
        );
      } finally {
        calloc.free(size);
        calloc.free(data);
      }
    });
  }

  static String _ssid(DOT11_SSID s) {
    final len = s.uSSIDLength.clamp(0, 32);
    final bytes = [for (var i = 0; i < len; i++) s.ucSSID[i]];
    try {
      return String.fromCharCodes(bytes);
    } catch (_) {
      return '';
    }
  }

  static String _mac(Array<Uint8> a) =>
      [for (var i = 0; i < 6; i++) a[i].toRadixString(16).padLeft(2, '0')].join(':');

  static String _phyName(DOT11_PHY_TYPE t) => switch (t) {
    dot11_phy_type_eht => 'Wi-Fi 7 (802.11be)',
    dot11_phy_type_he => 'Wi-Fi 6/6E (802.11ax)',
    dot11_phy_type_vht => 'Wi-Fi 5 (802.11ac)',
    dot11_phy_type_ht => 'Wi-Fi 4 (802.11n)',
    _ => 'Legacy 802.11a/b/g',
  };

  /// Parses HT Operation (61), VHT Operation (192) and HE Operation
  /// (255/ext 36) elements. Returns (width MHz, centre frequency MHz).
  static (int, int?) _widthFromIes(Pointer<Uint8> ies, int len, int primaryFreq) {
    var width = 20;
    int? centre;
    final band = bandOf(primaryFreq);
    var i = 0;
    while (i + 2 <= len) {
      final id = ies[i];
      final l = ies[i + 1];
      if (i + 2 + l > len) break;
      final v = i + 2;
      if (id == 61 && l >= 2) {
        final offset = ies[v + 1] & 0x03; // 1 = above, 3 = below
        final staWidth = (ies[v + 1] >> 2) & 0x01;
        if (staWidth == 1 && offset != 0) {
          width = 40;
          centre = primaryFreq + (offset == 1 ? 10 : -10);
        }
      } else if (id == 192 && l >= 3 && band == WifiBand.ghz5) {
        final w = ies[v];
        final seg0 = ies[v + 1];
        final seg1 = ies[v + 2];
        if (w == 1) {
          width = (seg1 != 0 && (seg1 - seg0).abs() == 8) ? 160 : 80;
          centre = frequencyOf(WifiBand.ghz5, width == 160 ? seg1 : seg0);
        } else if (w == 2) {
          width = 160;
          centre = frequencyOf(WifiBand.ghz5, seg0);
        }
      } else if (id == 255 && l >= 7 && ies[v] == 36 && band == WifiBand.ghz6) {
        // HE Operation: 6 GHz Operation Information present if bit 17 set.
        final params = ies[v + 1] | (ies[v + 2] << 8) | (ies[v + 3] << 16);
        final vhtPresent = (params >> 14) & 1;
        final coHosted = (params >> 15) & 1;
        final sixPresent = (params >> 17) & 1;
        var o = v + 1 + 3 + 1 + 2 + (vhtPresent == 1 ? 3 : 0) + (coHosted == 1 ? 1 : 0);
        if (sixPresent == 1 && o + 3 <= v + l) {
          final ctrl = ies[o + 1] & 0x03; // 0=20 1=40 2=80 3=160/80+80
          width = const [20, 40, 80, 160][ctrl];
          final cf0 = ies[o + 2];
          final cf1 = ies[o + 3];
          centre = frequencyOf(WifiBand.ghz6, ctrl == 3 && cf1 != 0 ? cf1 : cf0);
          o += 5;
        }
      }
      i = v + l;
    }
    return (width, centre);
  }
}
