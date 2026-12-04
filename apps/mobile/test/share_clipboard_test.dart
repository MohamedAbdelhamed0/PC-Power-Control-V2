import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_power_mobile/app.dart';
import 'package:pc_power_mobile/features/clipboard/controller/clipboard_inbox.dart';
import 'package:pc_power_mobile/features/clipboard/domain/clipboard_transfer.dart';
import 'package:pc_power_mobile/features/connection/domain/connection.dart';
import 'package:pc_power_mobile/features/discovery/controller/discovery_controller.dart';
import 'package:pc_power_mobile/features/discovery/domain/discovery.dart';
import 'package:pc_power_mobile/features/share/controller/share_controller.dart';
import 'package:pc_power_mobile/features/share/domain/shared_items.dart';

const _pc = NearbyPc(
  id: 'test-pc',
  name: 'Test PC',
  version: 1,
  addresses: ['127.0.0.1'],
  port: 48731,
);

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('Android shares require confirmation in ${brightness.name}', (
      tester,
    ) async {
      final source = StreamController<SharedItems>();
      final sender = _Sender();
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(source.close);
      tester.binding.platformDispatcher.platformBrightnessTestValue =
          brightness;
      addTearDown(
        tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            androidSharesProvider.overrideWithValue(source.stream),
            discoveryRepositoryProvider.overrideWithValue(_Discovery()),
            shareTargetsProvider.overrideWith((ref) => [_pc]),
            shareSenderProvider.overrideWithValue(sender),
          ],
          child: const MobileApp(),
        ),
      );
      SharedItems item() => SharedItems.fromMessage({
        'text': 'https://example.test/',
        'files': [
          {'uri': 'content://share/photo', 'name': 'Photo.png'},
          {'uri': 'content://share/notes', 'name': 'Notes.pdf'},
        ],
      });
      source.add(item());
      await tester.pumpAndSettle();
      expect(find.text('Photo.png'), findsOneWidget);
      expect(sender.sent, isEmpty);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(sender.sent, isEmpty);

      source.add(item());
      await tester.pumpAndSettle();
      final sendButton = find.ancestor(
        of: find.text('Send to PC'),
        matching: find.byWidgetPredicate((widget) => widget is FilledButton),
      );
      await tester.ensureVisible(sendButton);
      expect(tester.widget<FilledButton>(sendButton).onPressed, isNotNull);
      await tester.tap(sendButton);
      await tester.pumpAndSettle();
      expect(sender.sent, ['Photo.png', 'Notes.pdf', 'https://example.test/']);
      expect(
        find.text('2 files queued. Follow progress in Files.'),
        findsOneWidget,
      );
      expect(
        find.text('Text copied to the Windows clipboard.'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'Phone copies while foreground and keeps a pending offer otherwise',
    (tester) async {
      var copied = '';
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final inbox = container.read(clipboardInboxProvider.notifier);
      final status = <String>[];
      PendingClipboard offer(String id, String text) => PendingClipboard(
        _pc.id,
        _pc.name,
        ClipboardOffer(id, text),
        (_, value) => status.add(value),
      );

      final background = offer('one', 'pending text');
      await inbox.receive(background);
      expect(status, ['pending']);
      expect(copied, isEmpty);
      expect(container.read(clipboardInboxProvider), same(background));

      inbox.setForeground(true);
      await inbox.copy(background);
      expect(copied, 'pending text');
      expect(status.last, 'copied');
      await inbox.receive(offer('two', '  https://example.test/  '));
      expect(copied, '  https://example.test/  ');
      expect(container.read(clipboardInboxProvider), isNull);
    },
  );
}

class _Discovery implements DiscoveryRepository {
  @override
  Stream<DiscoveryEvent> get events => const Stream.empty();

  @override
  Future<void> refresh() async {}
}

class _Sender implements ShareSender {
  final sent = <String>[];

  @override
  Future<ConnectionUpdate> connect(NearbyPc pc) async => const ConnectionUpdate(
    ConnectionPhase.connected,
    filesAvailable: true,
    clipboardAvailable: true,
  );

  @override
  Future<void> file(NearbyPc pc, SharedFile file) async => sent.add(file.name);

  @override
  Future<void> text(NearbyPc pc, String text) async => sent.add(text);
}
