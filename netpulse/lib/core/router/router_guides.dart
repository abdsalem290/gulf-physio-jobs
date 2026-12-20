// Guided Assistant Mode: model-specific step-by-step instructions for routers
// that cannot be configured automatically. Steps are filled with the exact
// values the analyzers recommended (channel, width, DNS, MTU).

import 'gateway_discovery.dart';

class Recommendation {
  Recommendation({this.channel24, this.channel5, this.width5, this.dns, this.mtu});
  final int? channel24;
  final int? channel5;
  final int? width5;
  final List<String>? dns;
  final int? mtu;
}

class GuideStep {
  GuideStep(this.title, this.detail);
  final String title;
  final String detail;
}

class RouterGuide {
  RouterGuide(this.vendor, this.loginHint, this.steps);
  final String vendor;
  final String loginHint;
  final List<GuideStep> steps;
}

class RouterGuides {
  static RouterGuide forRouter(RouterInfo r, Recommendation rec) {
    final v = r.vendorKey;
    final url = r.adminUrl ?? 'http://${r.gatewayIp}';
    final dns = rec.dns?.join(' and ') ?? '1.1.1.1 and 1.0.0.1';
    final ch24 = rec.channel24?.toString() ?? 'the recommended channel';
    final ch5 = rec.channel5?.toString() ?? 'the recommended channel';
    final w5 = rec.width5 != null ? '${rec.width5} MHz' : '80 MHz';
    final backup = GuideStep('Back up first',
        'Before changing anything, save a backup of the current configuration (usually System Tools / Administration > Backup). Take a screenshot of each page you change.');

    if (v.contains('tp-link') || v.contains('mercusys')) {
      return RouterGuide('TP-Link', 'Open $url (or tplinkwifi.net) and sign in with the admin password.', [
        backup,
        GuideStep('Wi-Fi channel', 'Advanced > Wireless > Wireless Settings. 2.4 GHz: Channel $ch24, Channel Width 20MHz. 5 GHz: Channel $ch5, Channel Width $w5. Save.'),
        GuideStep('Band steering', 'Advanced > Wireless > Wireless Settings: enable Smart Connect so both bands share one name.'),
        GuideStep('DNS', 'Advanced > Network > Internet: Advanced settings > DNS Address: Use the following DNS addresses: $dns. Save.'),
        GuideStep('QoS', 'Advanced > QoS: enable QoS and set Upload/Download bandwidth to about 90% of your measured speed.'),
        if (rec.mtu != null) GuideStep('MTU', 'Advanced > Network > Internet > Advanced: MTU Size ${rec.mtu}.'),
      ]);
    }
    if (v.contains('asus')) {
      return RouterGuide('ASUS', 'Open $url (or router.asus.com).', [
        backup,
        GuideStep('Wi-Fi channel', 'Advanced Settings > Wireless > General. Band 2.4 GHz: Control Channel $ch24, Channel bandwidth 20 MHz. Band 5 GHz: Control Channel $ch5, Channel bandwidth $w5. Apply.'),
        GuideStep('Band steering', 'Wireless > General: enable Smart Connect.'),
        GuideStep('DNS', 'Advanced Settings > WAN > Internet Connection: Connect to DNS Server automatically = No; DNS Server: $dns. Apply.'),
        GuideStep('QoS (bufferbloat)', 'Adaptive QoS > QoS: enable, type "Cake" or "Traditional", bandwidth about 90% of measured speed.'),
      ]);
    }
    if (v.contains('netgear')) {
      return RouterGuide('NETGEAR', 'Open $url (or routerlogin.net).', [
        backup,
        GuideStep('Wi-Fi channel', 'Advanced > Setup > Wireless Setup: 2.4 GHz Channel $ch24; 5 GHz Channel $ch5. Apply.'),
        GuideStep('DNS', 'Basic > Internet: Domain Name Server (DNS) Address = Use These DNS Servers: $dns. Apply.'),
        GuideStep('QoS', 'Advanced > Setup > QoS Setup: enable Dynamic QoS or Upstream QoS.'),
      ]);
    }
    if (v.contains('huawei') || v.contains('stc')) {
      return RouterGuide('Huawei', 'Open $url (often 192.168.3.1 or 192.168.8.1).', [
        backup,
        GuideStep('Wi-Fi channel', 'More Functions > Wi-Fi Settings > Wi-Fi Advanced: 2.4 GHz channel $ch24 (20 MHz); 5 GHz channel $ch5 ($w5). Save.'),
        GuideStep('DNS', 'More Functions > Network Settings > LAN / Internet: manual DNS $dns.'),
      ]);
    }
    if (v.contains('zte')) {
      return RouterGuide('ZTE', 'Open $url and sign in (ISP routers may use a "user" account with limited menus).', [
        backup,
        GuideStep('Wi-Fi channel', 'Local Network > WLAN > WLAN Basic / Advanced: Channel $ch24 for 2.4 GHz at 20MHz; Channel $ch5 for 5 GHz at $w5.'),
        GuideStep('DNS', 'Local Network > LAN > DHCP Server: Primary/Secondary DNS = $dns.'),
      ]);
    }
    if (v.contains('fritz') || v.contains('avm')) {
      return RouterGuide('AVM FRITZ!Box', 'Open http://fritz.box. Automated Mode supports FRITZ!Box over TR-064: enable "Allow access for applications" in Home Network > Network > Network Settings.', [
        backup,
        GuideStep('Wi-Fi channel', 'Wi-Fi > Radio Channel > Adjust radio channel settings: 2.4 GHz channel $ch24, 5 GHz channel $ch5.'),
        GuideStep('DNS', 'Internet > Account Information > DNS Server: Use other DNSv4 servers: $dns.'),
      ]);
    }
    if (v.contains('openwrt')) {
      return RouterGuide('OpenWrt', 'Open $url (LuCI).', [
        backup,
        GuideStep('Wi-Fi channel', 'Network > Wireless > Edit radio: Channel $ch24 / $ch5, Width 20 MHz / $w5.'),
        GuideStep('DNS', 'Network > Interfaces > WAN > Advanced: uncheck "Use DNS servers advertised by peer", add $dns.'),
        GuideStep('SQM (bufferbloat)', 'Install luci-app-sqm; Network > SQM QoS: cake / piece_of_cake.qos at 90% of measured speeds.'),
      ]);
    }
    return RouterGuide(r.vendor ?? 'Your router', 'Open $url in a browser. The admin password is often on a sticker under the router.', [
      backup,
      GuideStep('Wi-Fi channel', 'Find Wireless / WLAN settings. 2.4 GHz: set Channel to $ch24 and Width to 20 MHz (not Auto). 5 GHz: Channel $ch5, Width $w5.'),
      GuideStep('Band steering', 'If there is "Smart Connect" or "Band Steering", enable it and use one network name.'),
      GuideStep('DNS', 'Find WAN / Internet or DHCP settings and set DNS servers to $dns.'),
      GuideStep('QoS', 'If there is QoS / SQM / Bandwidth Control, enable it at about 90% of your measured speed to cut lag under load.'),
      GuideStep('Firmware', 'Check System / Administration > Firmware Upgrade for updates.'),
    ]);
  }
}
