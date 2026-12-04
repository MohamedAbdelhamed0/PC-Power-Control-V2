import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import 'features/barcode/presentation/scan_history_page.dart';
import 'features/barcode/presentation/scanner_page.dart';
import 'features/clipboard/presentation/clipboard_page.dart';
import 'features/connection/controller/connection_controller.dart';
import 'features/connection/presentation/connection_page.dart';
import 'features/discovery/domain/discovery.dart';
import 'features/discovery/presentation/nearby_page.dart';
import 'features/files/presentation/files_page.dart';
import 'features/gamepad/presentation/gamepad_page.dart';
import 'features/quick/presentation/quick_page.dart';
import 'features/presentation_remote/presentation/presentation_page.dart';
import 'features/remote_desktop/presentation/desktop_page.dart';
import 'features/share/controller/share_controller.dart';
import 'features/share/domain/shared_items.dart';
import 'features/share/presentation/share_page.dart';

class MobileApp extends ConsumerStatefulWidget {
  const MobileApp({super.key});

  @override
  ConsumerState<MobileApp> createState() => _MobileAppState();
}

class _MobileAppState extends ConsumerState<MobileApp> {
  late final AppLifecycleListener _lifecycle;
  final _shares = <SharedItems>[];
  bool _openingShare = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: _appStateChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _appStateChanged(WidgetsBinding.instance.lifecycleState);
    });
  }

  void _appStateChanged(AppLifecycleState? state) {
    ref
        .read(connectionProvider.notifier)
        .setForeground(state == AppLifecycleState.resumed);
  }

  void _enqueueShare(SharedItems share) {
    _shares.add(share);
    if (_openingShare) return;
    _openingShare = true;
    unawaited(
      Future<void>.microtask(() async {
        try {
          while (mounted && _shares.isNotEmpty) {
            await _router.push<void>('/share', extra: _shares.removeAt(0));
          }
        } finally {
          _openingShare = false;
        }
      }),
    );
  }

  late final _router = GoRouter(
    routes: [
      GoRoute(
        path: '/share',
        redirect: (context, state) => state.extra is SharedItems ? null : '/',
        builder: (context, state) =>
            SharePage(share: state.extra as SharedItems),
      ),
      GoRoute(
        path: '/clipboard',
        redirect: (context, state) =>
            state.extra is ClipboardDestination ? null : '/',
        builder: (context, state) =>
            ClipboardPage(pc: state.extra as ClipboardDestination),
      ),
      GoRoute(
        path: '/presentation',
        redirect: (context, state) => state.extra is NearbyPc ? null : '/',
        builder: (context, state) =>
            PresentationPage(pc: state.extra as NearbyPc),
      ),
      GoRoute(
        path: '/quick',
        redirect: (context, state) => state.extra is NearbyPc ? null : '/',
        builder: (context, state) => QuickPage(pc: state.extra as NearbyPc),
      ),
      GoRoute(
        path: '/scanner',
        builder: (context, state) => ScannerPage(pc: state.extra as NearbyPc?),
      ),
      GoRoute(
        path: '/scan-history',
        builder: (context, state) => const ScanHistoryPage(),
      ),
      GoRoute(
        path: '/files',
        redirect: (context, state) => state.extra is NearbyPc ? null : '/',
        builder: (context, state) => FilesPage(pc: state.extra as NearbyPc),
      ),
      GoRoute(
        path: '/gamepad',
        redirect: (context, state) => state.extra is NearbyPc ? null : '/',
        builder: (context, state) => GamepadPage(pc: state.extra as NearbyPc),
      ),
      GoRoute(
        path: '/desktop',
        redirect: (context, state) =>
            state.extra is DesktopRouteArgs ? null : '/',
        builder: (context, state) =>
            DesktopPage(args: state.extra as DesktopRouteArgs),
      ),
      GoRoute(
        path: '/',
        builder: (context, state) => const NearbyPage(),
        routes: [
          GoRoute(
            path: 'connection',
            redirect: (context, state) => state.extra is NearbyPc ? null : '/',
            builder: (context, state) =>
                ConnectionPage(pc: state.extra as NearbyPc),
          ),
        ],
      ),
    ],
  );

  @override
  void dispose() {
    _lifecycle.dispose();
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      sharedItemsProvider,
      (previous, next) => next.whenData(_enqueueShare),
    );
    return MaterialApp.router(
      title: 'PC Power Control',
      theme: PcPowerTheme.light,
      darkTheme: PcPowerTheme.dark,
      routerConfig: _router,
    );
  }
}
