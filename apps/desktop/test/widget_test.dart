import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_power_desktop/app.dart';
import 'package:pc_power_desktop/features/barcode/domain/barcode_receiver.dart';
import 'package:pc_power_desktop/features/clipboard/domain/clipboard_delivery.dart';
import 'package:pc_power_desktop/features/host/controller/host_controller.dart';
import 'package:pc_power_desktop/features/host/domain/host.dart';
import 'package:pc_power_desktop/features/quick/domain/quick_settings.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

void main() {
  const elevation = MethodChannel('pc_power/windows_elevation');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  var elevated = false;
  var restartRequests = 0;

  setUp(() {
    elevated = false;
    restartRequests = 0;
    messenger.setMockMethodCallHandler(elevation, (call) async {
      if (call.method == 'isElevated') return elevated;
      expect(call.method, 'restartElevated');
      restartRequests++;
      return false;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(elevation, null));

  for (final brightness in Brightness.values) {
    testWidgets('Host, approve and show phones in ${brightness.name}', (
      tester,
    ) async {
      final repository = _Repository();
      tester.binding.platformDispatcher.platformBrightnessTestValue =
          brightness;
      addTearDown(
        tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [hostRepositoryProvider.overrideWithValue(repository)],
          child: const DesktopApp(),
        ),
      );
      await tester.pumpAndSettle();
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.theme, same(PcPowerTheme.light));
      expect(app.darkTheme, same(PcPowerTheme.dark));
      expect(find.text('Office PC'), findsOneWidget);
      await tester.tap(find.text('Start hosting'));
      await tester.pumpAndSettle();
      expect(find.text('0831 4277'), findsOneWidget);
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      expect(find.text('1 connected'), findsOneWidget);
      await tester.tap(find.text('Paired phones').first);
      await tester.pumpAndSettle();
      expect(find.text('Test Android'), findsOneWidget);
      await tester.tap(find.text('Revoke'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Revoke access'));
      await tester.pumpAndSettle();
      expect(find.text('No paired phones'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      unawaited(repository.close());
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets(
      'Windows settings save and retain values in ${brightness.name}',
      (tester) async {
        const channel = MethodChannel('pc_power/windows_settings');
        var launchAtSignIn = false;
        var minimizeToTray = false;
        messenger.setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getSettings':
              return {
                'launchAtSignIn': launchAtSignIn,
                'minimizeToTray': minimizeToTray,
              };
            case 'setLaunchAtSignIn':
              launchAtSignIn = call.arguments as bool;
            case 'setMinimizeToTray':
              minimizeToTray = call.arguments as bool;
            default:
              throw MissingPluginException(call.method);
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final repository = _Repository();
        addTearDown(repository.close);
        tester.binding.platformDispatcher.platformBrightnessTestValue =
            brightness;
        addTearDown(
          tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [hostRepositoryProvider.overrideWithValue(repository)],
            child: const DesktopApp(),
          ),
        );
        await tester.pumpAndSettle();
        final settings = find.text('Settings').first;
        final startup = find.widgetWithText(
          SwitchListTile,
          'Launch at Windows sign-in',
        );
        final tray = find.widgetWithText(
          SwitchListTile,
          'Minimize to notification area',
        );
        await tester.tap(settings);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(startup).value, isFalse);
        expect(tester.widget<SwitchListTile>(tray).value, isFalse);
        await tester.tap(startup);
        await tester.pumpAndSettle();
        await tester.tap(tray);
        await tester.pumpAndSettle();
        expect(launchAtSignIn, isTrue);
        expect(minimizeToTray, isTrue);
        await tester.tap(find.text('Host').first);
        await tester.pumpAndSettle();
        await tester.tap(settings);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(startup).value, isTrue);
        expect(tester.widget<SwitchListTile>(tray).value, isTrue);
        await tester.tap(startup);
        await tester.pumpAndSettle();
        expect(launchAtSignIn, isFalse);
        expect(minimizeToTray, isTrue);
      },
    );
  }

  for (final brightness in Brightness.values) {
    testWidgets('Barcode receiver requires opt-in in ${brightness.name}', (
      tester,
    ) async {
      final repository = _Repository();
      addTearDown(repository.close);
      tester.binding.platformDispatcher.platformBrightnessTestValue =
          brightness;
      addTearDown(
        tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [hostRepositoryProvider.overrideWithValue(repository)],
          child: const DesktopApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Barcode').first);
      await tester.pumpAndSettle();
      expect(find.text('Hosting is stopped'), findsOneWidget);
      await repository.decide('request', true);
      await tester.pumpAndSettle();
      final enable = find.widgetWithText(FilledButton, 'Turn on receiver');
      expect(tester.widget<FilledButton>(enable).onPressed, isNull);
      await tester.tap(
        find.byWidgetPredicate((widget) => widget is DropdownButton<String>),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test Android').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('None'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tab').last);
      await tester.pumpAndSettle();
      await tester.tap(enable);
      await tester.pumpAndSettle();
      expect(find.text('Receiver on'), findsOneWidget);
      expect(find.text('After each scan: Tab'), findsOneWidget);
      await tester.tap(find.text('Turn off receiver'));
      await tester.pumpAndSettle();
      expect(find.text('Receiver off'), findsOneWidget);
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets(
      'Favorite membership and routine trigger in ${brightness.name}',
      (tester) async {
        final repository = _Repository();
        addTearDown(repository.close);
        tester.binding.platformDispatcher.platformBrightnessTestValue =
            brightness;
        addTearDown(
          tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [hostRepositoryProvider.overrideWithValue(repository)],
            child: const DesktopApp(),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Apps & routine').first);
        await tester.pumpAndSettle();
        final run = find.ancestor(
          of: find.text('Run work routine'),
          matching: find.byWidgetPredicate((widget) => widget is FilledButton),
        );
        expect(tester.widget<FilledButton>(run).onPressed, isNull);
        final include = find.widgetWithText(
          CheckboxListTile,
          'Include in work routine',
        );
        await tester.ensureVisible(include);
        await tester.tap(include);
        await tester.pumpAndSettle();
        await tester.ensureVisible(run);
        expect(tester.widget<FilledButton>(run).onPressed, isNotNull);
        final trigger = find.byWidgetPredicate(
          (widget) => widget is DropdownButton<RoutineTrigger>,
        );
        await tester.ensureVisible(trigger);
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        await tester.tap(find.text('When the Windows app opens').last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(OutlinedButton, 'Save trigger'));
        await tester.pumpAndSettle();
        expect(repository.trigger, RoutineTrigger.windows);
        await tester.tap(run);
        await tester.pumpAndSettle();
        expect(find.text('1 app opened.'), findsOneWidget);
      },
    );
  }

  for (final brightness in Brightness.values) {
    testWidgets(
      'Windows sends clipboard to the connected phone in ${brightness.name}',
      (tester) async {
        final repository = _Repository();
        addTearDown(repository.close);
        const link = 'https://example.test/é';
        messenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async =>
              call.method == 'Clipboard.getData' ? {'text': link} : null,
        );
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        tester.binding.platformDispatcher.platformBrightnessTestValue =
            brightness;
        addTearDown(
          tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [hostRepositoryProvider.overrideWithValue(repository)],
            child: const DesktopApp(),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Clipboard').first);
        await tester.pumpAndSettle();
        expect(find.text('No phones available'), findsOneWidget);
        await repository.decide('request', true);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Send clipboard to phone'));
        await tester.pumpAndSettle();
        expect(repository.clipboardText, link);
        expect(find.text('Test Android copied the text.'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'Standard mode offers administrator restart and handles cancellation',
    (tester) async {
      final repository = _Repository();
      addTearDown(repository.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [hostRepositoryProvider.overrideWithValue(repository)],
          child: const DesktopApp(),
        ),
      );
      await tester.pumpAndSettle();
      final restart = find.widgetWithText(
        OutlinedButton,
        'Run as administrator',
      );
      expect(find.text('Standard privileges'), findsOneWidget);
      await tester.ensureVisible(restart);
      await tester.tap(restart);
      await tester.pumpAndSettle();
      expect(restartRequests, 1);
      expect(find.text('Windows approval was cancelled.'), findsOneWidget);
      await tester.ensureVisible(find.text('Start hosting'));
      await tester.tap(find.text('Start hosting'));
      await tester.pumpAndSettle();
      expect(tester.widget<OutlinedButton>(restart).onPressed, isNull);
    },
  );

  testWidgets('An elevated app reports administrator access', (tester) async {
    elevated = true;
    final repository = _Repository();
    addTearDown(repository.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [hostRepositoryProvider.overrideWithValue(repository)],
        child: const DesktopApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Running as administrator'), findsOneWidget);
    expect(find.text('Run as administrator'), findsNothing);
    expect(restartRequests, 0);
  });
}

class _Repository implements HostRepository, HostQuickActions, HostClipboard {
  final _events = StreamController<HostEvent>.broadcast();
  RoutineTrigger trigger = RoutineTrigger.manual;
  bool included = false;
  int? opened;
  String? clipboardText;

  @override
  Stream<HostEvent> get events => _events.stream;

  void _status({
    bool hosting = false,
    PairRequest? pending,
    List<PairedPhone> phones = const [],
    BarcodeReceiver? barcodeReceiver,
    ClipboardDelivery? clipboardDelivery,
  }) {
    _events.add(
      HostChanged(
        HostStatus(
          name: 'Office PC',
          hosting: hosting,
          pending: pending,
          phones: phones,
          barcodeReceiver: barcodeReceiver,
          clipboardDelivery: clipboardDelivery,
          quickSettings: QuickSettings(
            favorites: [
              WindowsFavorite(
                'editor',
                'Work editor',
                r'C:\Work\Editor.exe',
                included,
              ),
            ],
            trigger: trigger,
            lastOpened: opened,
          ),
        ),
      ),
    );
  }

  @override
  Future<void> open() async => _status();

  @override
  Future<void> start() async => _status(
    hosting: true,
    pending: const PairRequest(
      id: 'request',
      phoneName: 'Test Android',
      code: '08314277',
    ),
  );

  @override
  Future<void> stop() async => _status();

  @override
  Future<void> endControl() async => _status(hosting: true);

  @override
  Future<void> setBarcodeReceiver(
    String? clientId,
    BarcodeSuffix suffix,
  ) async => _status(
    hosting: true,
    phones: const [
      PairedPhone(id: 'phone', name: 'Test Android', connected: true),
    ],
    barcodeReceiver: clientId == null
        ? null
        : BarcodeReceiver(clientId: clientId, suffix: suffix),
  );

  @override
  Future<void> decide(String requestId, bool approve) async => _status(
    hosting: true,
    phones: [
      if (approve)
        const PairedPhone(
          id: 'phone',
          name: 'Test Android',
          connected: true,
          clipboard: true,
        ),
    ],
  );

  @override
  Future<void> revoke(String clientId) async => _status(hosting: true);

  @override
  Future<void> quickCommand(
    String type, [
    Map<String, Object> fields = const {},
  ]) async {
    switch (type) {
      case 'quick_include':
        included = fields['included'] == true;
      case 'quick_startup':
        trigger = RoutineTrigger.values.byName(
          (fields['startup'] as Map)['mode'] as String,
        );
      case 'quick_run':
        opened = 1;
    }
    _status();
  }

  @override
  Future<void> sendClipboard(String phoneId, String text) async {
    expect(phoneId, 'phone');
    clipboardText = text;
    _status(
      hosting: true,
      phones: const [
        PairedPhone(
          id: 'phone',
          name: 'Test Android',
          connected: true,
          clipboard: true,
        ),
      ],
      clipboardDelivery: const ClipboardDelivery('Test Android', 'copied'),
    );
  }

  @override
  Future<void> close() => _events.close();
}
