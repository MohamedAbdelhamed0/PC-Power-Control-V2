import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_power_mobile/app.dart';
import 'package:pc_power_mobile/features/connection/controller/connection_controller.dart';
import 'package:pc_power_mobile/features/connection/domain/connection.dart';
import 'package:pc_power_mobile/features/discovery/controller/discovery_controller.dart';
import 'package:pc_power_mobile/features/discovery/domain/discovery.dart';
import 'package:pc_power_mobile/features/quick/domain/quick.dart';
import 'package:pc_power_mobile/features/share/controller/share_controller.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('Discover and confirm a PC in ${brightness.name}', (
      tester,
    ) async {
      final discovery = _Discovery();
      final connection = _Connection();
      tester.view.physicalSize = const Size(412, 870);
      tester.view.devicePixelRatio = 1;
      tester.binding.platformDispatcher.platformBrightnessTestValue =
          brightness;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(
        tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            androidSharesProvider.overrideWithValue(const Stream.empty()),
            discoveryRepositoryProvider.overrideWithValue(discovery),
            connectionRepositoryProvider.overrideWithValue(connection),
          ],
          child: const MobileApp(),
        ),
      );
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.theme, same(PcPowerTheme.light));
      expect(app.darkTheme, same(PcPowerTheme.dark));
      expect(find.text('Looking for PCs'), findsOneWidget);
      const pc = NearbyPc(
        id: 'a1',
        name: 'Office PC',
        version: 1,
        addresses: ['192.168.1.10'],
        port: 48731,
      );
      discovery.controller.add(const PcFound('service-a', pc));
      discovery.controller.add(const PcFound('service-b', pc));
      await tester.pumpAndSettle();
      expect(find.text('Office PC'), findsOneWidget);
      discovery.controller.add(const PcLost('service-a'));
      await tester.pumpAndSettle();
      expect(find.text('Office PC'), findsOneWidget);
      await tester.tap(find.text('Office PC'));
      await tester.pumpAndSettle();
      expect(find.text('0831 4277'), findsOneWidget);
      await tester.tap(find.text('Codes match'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test connection'));
      await tester.pumpAndSettle();
      expect(find.text('Round trip: 4.0 ms'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(connection.session.closed, isFalse);
      expect(find.text('Connected'), findsOneWidget);
      await tester.tap(find.text('Office PC'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Disconnect'));
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(connection.session.closed, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      unawaited(discovery.controller.close());
    });
  }
  for (final brightness in Brightness.values) {
    testWidgets(
      'Media, favorite apps, and presentation in ${brightness.name}',
      (tester) async {
        const pc = NearbyPc(
          id: 'quick-pc',
          name: 'Work PC',
          version: 1,
          addresses: ['127.0.0.1'],
          port: 48731,
        );
        final discovery = _Discovery();
        final session = _QuickSession();
        tester.view.physicalSize = const Size(390, 840);
        tester.view.devicePixelRatio = 1;
        tester.binding.platformDispatcher.platformBrightnessTestValue =
            brightness;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(
          tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              androidSharesProvider.overrideWithValue(const Stream.empty()),
              discoveryRepositoryProvider.overrideWithValue(discovery),
              connectionRepositoryProvider.overrideWithValue(
                _Connection(session),
              ),
            ],
            child: const MobileApp(),
          ),
        );
        discovery.controller.add(const PcFound('work', pc));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Work PC'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Codes match'));
        await tester.pumpAndSettle();
        expect(session.commands, ['startup']);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(session.commands, ['startup']);

        await tester.tap(find.text('Media & apps'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Play / pause'));
        await tester.pumpAndSettle();
        expect(session.commands, contains('media:play_pause'));
        await tester.ensureVisible(find.text('Office editor'));
        await tester.tap(find.text('Office editor'));
        await tester.pumpAndSettle();
        expect(session.commands, contains('launch:editor'));
        await tester.tap(find.text('Run work routine'));
        await tester.pumpAndSettle();
        expect(session.commands, contains('routine'));
        expect(find.text('Office editor opened'), findsOneWidget);
        await tester.tap(find.byTooltip('Back'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Presentation'));
        await tester.tap(find.text('Presentation'));
        await tester.pumpAndSettle();

        expect(find.text('00:00'), findsOneWidget);
        for (final (label, key) in [
          ('Next slide', 'next'),
          ('Previous', 'previous'),
          ('Blank / show slide', 'toggle_blank'),
        ]) {
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
          expect(session.commands.last, 'presentation:$key');
        }
        await tester.ensureVisible(find.text('Start timer'));
        await tester.tap(find.text('Start timer'));
        await tester.pumpAndSettle();
        expect(find.text('Pause timer'), findsOneWidget);
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 1100));
        });
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('00:00'), findsNothing);
        await tester.tap(find.text('Pause timer'));
        await tester.pumpAndSettle();
        expect(find.text('Pause timer'), findsNothing);
        await tester.tap(find.text('Reset timer'));
        await tester.pumpAndSettle();
        expect(find.text('00:00'), findsOneWidget);
        session._controller.add(
          const ConnectionUpdate(
            ConnectionPhase.disconnected,
            detail: 'access_revoked',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('PC disconnected'), findsOneWidget);
        final nextSlide = find.ancestor(
          of: find.text('Next slide'),
          matching: find.byWidgetPredicate((widget) => widget is FilledButton),
        );
        expect(tester.widget<FilledButton>(nextSlide).onPressed, isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        unawaited(discovery.controller.close());
      },
    );
  }
}

class _Discovery implements DiscoveryRepository {
  final controller = StreamController<DiscoveryEvent>.broadcast();

  @override
  Stream<DiscoveryEvent> get events => controller.stream;

  @override
  Future<void> refresh() async {}
}

class _Connection implements ConnectionRepository {
  _Connection([_Session? session]) : session = session ?? _Session();
  final _Session session;

  @override
  PcSession sessionFor(NearbyPc pc) => session;

  @override
  Future<void> forget(String hostId) async {}
}

class _Session implements PcSession {
  final _controller = StreamController<ConnectionUpdate>();
  bool closed = false;

  @override
  Stream<ConnectionUpdate> get updates => _controller.stream;

  @override
  void start() => _controller.add(
    const ConnectionUpdate(ConnectionPhase.compareCode, code: '08314277'),
  );

  @override
  void confirmCode() =>
      _controller.add(const ConnectionUpdate(ConnectionPhase.connected));

  @override
  void test() => _controller.add(
    const ConnectionUpdate(
      ConnectionPhase.connected,
      roundTrip: Duration(milliseconds: 4),
    ),
  );

  @override
  Future<void> close() async {
    closed = true;
    unawaited(_controller.close());
  }
}

class _QuickSession extends _Session implements QuickSession {
  final commands = <String>[];

  @override
  void confirmCode() => _controller.add(
    const ConnectionUpdate(
      ConnectionPhase.connected,
      quickAvailable: true,
      presentationAvailable: true,
    ),
  );

  @override
  Future<Map<String, dynamic>> quickRequest(
    String op, [
    Map<String, Object> fields = const {},
  ]) async {
    commands.add(switch (op) {
      'media' => 'media:${fields['key']}',
      'presentation' => 'presentation:${fields['key']}',
      'launch' => 'launch:${fields['appId']}',
      _ => op,
    });
    return switch (op) {
      'catalog' => {
        'favorites': [
          {'id': 'editor', 'name': 'Office editor', 'inRoutine': true},
        ],
      },
      'launch' || 'routine' => {
        'results': [
          {'name': 'Office editor', 'opened': true},
        ],
      },
      _ => {},
    };
  }
}
