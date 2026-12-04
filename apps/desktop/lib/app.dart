import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import 'features/barcode/presentation/barcode_receiver_page.dart';
import 'features/clipboard/presentation/clipboard_page.dart';
import 'features/host/presentation/host_pages.dart';
import 'features/files/presentation/files_page.dart';
import 'features/quick/presentation/quick_settings_page.dart';
import 'features/settings/presentation/settings_page.dart';

class DesktopApp extends StatefulWidget {
  const DesktopApp({super.key});

  @override
  State<DesktopApp> createState() => _DesktopAppState();
}

class _DesktopAppState extends State<DesktopApp> {
  late final _router = GoRouter(
    routes: [
      ShellRoute(
        builder: (context, state, child) =>
            DesktopShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(path: '/', builder: (context, state) => const HostPage()),
          GoRoute(
            path: '/files',
            builder: (context, state) => const FilesPage(),
          ),
          GoRoute(
            path: '/quick',
            builder: (context, state) => const QuickSettingsPage(),
          ),
          GoRoute(
            path: '/clipboard',
            builder: (context, state) => const ClipboardPage(),
          ),
          GoRoute(
            path: '/barcode',
            builder: (context, state) => const BarcodeReceiverPage(),
          ),
          GoRoute(
            path: '/phones',
            builder: (context, state) => const PairedPhonesPage(),
          ),
          GoRoute(
            path: '/settings',
            builder: (context, state) => const SettingsPage(),
          ),
        ],
      ),
    ],
  );

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    title: 'PC Power Control',
    theme: PcPowerTheme.light,
    darkTheme: PcPowerTheme.dark,
    routerConfig: _router,
  );
}
