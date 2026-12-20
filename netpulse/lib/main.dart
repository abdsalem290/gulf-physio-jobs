import 'package:material_ui/material_ui.dart';

import 'app_controller.dart';
import 'platform/native_bridge.dart';
import 'ui/pages.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = AppController(NetPlatform.instance);
  runApp(NetPulseApp(controller: controller));
  controller.init();
}

class NetPulseApp extends StatelessWidget {
  const NetPulseApp({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF0E7C86);
    return MaterialApp(
      title: 'NetPulse Optimizer',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true),
      darkTheme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.dark, useMaterial3: true),
      home: HomeShell(controller: controller),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller});
  final AppController controller;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  static const _dest = [
    (Icons.speed, 'Overview'),
    (Icons.network_check, 'Speed'),
    (Icons.wifi, 'Wi-Fi'),
    (Icons.dns, 'DNS & MTU'),
    (Icons.router, 'Router'),
    (Icons.tune, 'Optimize'),
  ];

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final pages = [
          OverviewPage(c: c, goTo: (i) => setState(() => _index = i)),
          SpeedPage(c: c),
          WifiPage(c: c),
          DnsPage(c: c),
          RouterPage(c: c),
          OptimizePage(c: c),
        ];
        final wide = MediaQuery.sizeOf(context).width >= 840;
        final body = SafeArea(child: pages[_index]);
        if (wide) {
          return Scaffold(
            body: Row(children: [
              NavigationRail(
                selectedIndex: _index,
                onDestinationSelected: (i) => setState(() => _index = i),
                labelType: NavigationRailLabelType.all,
                leading: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Icon(Icons.bolt, size: 32),
                ),
                destinations: [for (final d in _dest) NavigationRailDestination(icon: Icon(d.$1), label: Text(d.$2))],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: body),
            ]),
          );
        }
        return Scaffold(
          body: body,
          bottomNavigationBar: NavigationBar(
            selectedIndex: _index,
            onDestinationSelected: (i) => setState(() => _index = i),
            labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
            destinations: [for (final d in _dest) NavigationDestination(icon: Icon(d.$1), label: d.$2)],
          ),
        );
      },
    );
  }
}
