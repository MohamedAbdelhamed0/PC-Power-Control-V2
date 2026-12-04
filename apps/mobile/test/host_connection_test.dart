import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show sin, pi;
import 'dart:typed_data' show Endian;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_power_mobile/features/barcode/domain/scan.dart';
import 'package:pc_power_mobile/features/clipboard/domain/clipboard_transfer.dart';
import 'package:pc_power_mobile/features/connection/data/lan_connection.dart';
import 'package:pc_power_mobile/features/connection/data/trust_store.dart';
import 'package:pc_power_mobile/features/connection/domain/connection.dart';
import 'package:pc_power_mobile/features/discovery/domain/discovery.dart';
import 'package:pc_power_mobile/features/files/data/file_worker.dart';
import 'package:pc_power_mobile/features/files/domain/transfer.dart';
import 'package:pc_power_mobile/features/quick/domain/quick.dart';
import 'package:pc_power_mobile/features/gamepad/domain/gamepad.dart';
import 'package:pc_power_mobile/features/remote_desktop/domain/desktop.dart';

class _NetworkTestBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

void main() {
  _NetworkTestBinding();
  final executable = Platform.environment['PC_POWER_HOST_TEST_EXE'];
  test(
    'Flutter and Rust pair, test, reconnect, deny, revoke and reject a changed key',
    () async {
      final directory = await Directory.systemTemp.createTemp('pc-power-test');
      addTearDown(() async => directory.delete(recursive: true));
      final portProbe = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      final port = portProbe.port;
      await portProbe.close();
      final host = await _Host.launch(executable!, directory, port);
      addTearDown(host.close);
      await host.send('start');
      await host.status((event) => event['hosting'] == true);

      final state =
          jsonDecode(
                await File.fromUri(
                  directory.uri.resolve('host.json'),
                ).readAsString(),
              )
              as Map<String, dynamic>;
      final pc = NearbyPc(
        id: state['host_id'] as String,
        name: 'Test PC',
        version: 1,
        addresses: const ['127.0.0.1'],
        port: port,
      );
      final trust = _MemoryTrust();
      final repository = LanConnection(
        trust: trust,
        phoneName: () async => 'Test Android',
      );
      final initial = _Client(repository, pc);
      addTearDown(initial.close);
      final comparison = await initial.next(ConnectionPhase.compareCode);
      final pairing =
          (await host.status((event) => event['pending'] != null))['pending']
              as Map;
      expect(comparison.code, pairing['code']);
      initial.session.confirmCode();
      await initial.next(ConnectionPhase.awaitingApproval);
      await host.send('approve', {'requestId': pairing['id']});
      final connected = await initial.next(ConnectionPhase.connected);
      expect(connected.desktopAvailable, isTrue);
      expect(connected.gamepadAvailable, isTrue);
      expect(connected.gamepadCoopAvailable, isTrue);
      expect(connected.trackpadAvailable, isTrue);
      await _verifyGamepad(initial.session);
      await _verifyXbox(initial.session);
      await _verifyCoop(initial.session, host, pc);
      await _verifyQuickTrackpad(initial.session, host);
      expect(connected.presentationAvailable, isTrue);
      expect(trust.records[pc.id]?.token.length, 64);
      await _verifyClipboard(
        initial.session as ClipboardSession,
        host,
        trust.records[pc.id]!.clientId,
      );
      await _verifyPresentation(initial.session as QuickSession);
      final quickFavorite = await _verifyQuick(
        initial.session as QuickSession,
        host,
        directory,
        trust.records[pc.id]!.clientId,
      );
      final barcode = initial.session as BarcodeSession;
      expect(
        await barcode.sendBarcode(
          'af062fcb-03a3-4fa4-b3c5-b2ed2b581aad',
          '0012345',
        ),
        ScanDelivery.receiverDisabled,
      );
      if (Platform.environment['PC_POWER_VERIFY_BARCODE'] == '1') {
        await _verifyBarcode(barcode, host, trust.records[pc.id]!.clientId);
      }

      initial.session.test();
      final tested = await initial.until((update) => update.roundTrip != null);
      expect(tested.roundTrip, isNotNull);
      await host.status((event) => event['lastTestPhone'] == 'Test Android');
      await _verifyFiles(
        initial.session,
        host,
        directory,
        trust.records[pc.id]!.clientId,
      );
      if (Platform.environment['PC_POWER_VERIFY_AUDIO'] == '1') {
        await _verifyAudio(initial.session, host, directory);
      }
      if (Platform.environment['PC_POWER_VERIFY_DESKTOP'] == '1') {
        await _verifyCapture(initial.session, host);
      }
      await host.send('stop');
      await host.status((event) => event['hosting'] == false);
      await initial.next(ConnectionPhase.disconnected);
      await host.close();

      final restarted = await _Host.launch(executable, directory, port);
      addTearDown(restarted.close);
      await restarted.send('start');
      await restarted.status((event) => event['hosting'] == true);
      final returning = _Client(repository, pc);
      addTearDown(returning.close);
      expect(
        (await returning.next(ConnectionPhase.connected)).quickAvailable,
        isTrue,
      );
      final returningQuick = returning.session as QuickSession;
      final catalog = await returningQuick.quickRequest('catalog');
      expect((catalog['favorites'] as List).single['id'], quickFavorite);
      if (Platform.environment['PC_POWER_VERIFY_INPUT'] == '1') {
        await _verifyCapture(
          returning.session,
          restarted,
          activeClient: returning,
        );
      }

      final other = _Client(
        LanConnection(
          trust: _MemoryTrust(),
          phoneName: () async => 'Other Android',
        ),
        pc,
      );
      addTearDown(other.close);
      await other.next(ConnectionPhase.compareCode);
      final otherPair =
          (await restarted.status(
                (event) => event['pending'] != null,
              ))['pending']
              as Map;
      await restarted.send('deny', {'requestId': otherPair['id']});
      expect(
        (await other.next(ConnectionPhase.disconnected)).detail,
        'pair_denied',
      );

      await restarted.send('barcode_settings', {
        'clientId': trust.records[pc.id]!.clientId,
        'suffix': 'none',
      });
      await restarted.status((event) => event['barcodeReceiver'] != null);
      await restarted.send('revoke', {
        'clientId': trust.records[pc.id]!.clientId,
      });
      expect(
        (await returning.next(ConnectionPhase.disconnected)).detail,
        'access_revoked',
      );
      await restarted.status(
        (event) =>
            event['barcodeReceiver'] == null &&
            (event['phones'] as List).isEmpty,
      );
      expect(
        await (returning.session as BarcodeSession).sendBarcode(
          '877b8f59-a593-4c41-a9dc-39f0e01cb2e0',
          '0012345',
        ),
        ScanDelivery.disconnected,
      );
      await expectLater(
        returningQuick.quickRequest('catalog'),
        throwsA(isA<QuickFailure>()),
      );
      final revoked = _Client(repository, pc);
      addTearDown(revoked.close);
      expect(
        (await revoked.next(ConnectionPhase.disconnected)).detail,
        'credential_rejected',
      );
      await restarted.close();

      final replacementDir = await Directory.systemTemp.createTemp(
        'pc-power-replacement',
      );
      addTearDown(() async => replacementDir.delete(recursive: true));
      final replacement = await _Host.launch(executable, replacementDir, port);
      addTearDown(replacement.close);
      await replacement.send('start');
      await replacement.status((event) => event['hosting'] == true);
      final changed = _Client(repository, pc);
      addTearDown(changed.close);
      expect(
        (await changed.next(ConnectionPhase.disconnected)).detail,
        'certificate_changed',
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
    skip: executable == null
        ? 'Run tool/check.ps1 to include the local Rust host'
        : false,
  );
}

Future<void> _verifyGamepad(PcSession connection) async {
  if (Platform.environment['PC_POWER_VERIFY_GAMEPAD'] != '1') return;
  final gamepad = (connection as GamepadSource).openGamepad()!;
  addTearDown(gamepad.close);
  final target = await _InputTarget.open(gamepad: true);
  await gamepad.start(GamepadMode.keyboard);
  gamepad.update(const GamepadReport().button(GamepadButton.a, true));
  expect((await target.event('gamepad_down'))['key'], 'Space');
  // Intentionally stop sending reports. Windows must release a held key.
  expect((await target.event('gamepad_up'))['key'], 'Space');
  gamepad.close();

  final next = (connection as GamepadSource).openGamepad()!;
  addTearDown(next.close);
  await next.start(GamepadMode.keyboard);
  next.update(const GamepadReport().button(GamepadButton.b, true));
  expect((await target.event('gamepad_down'))['key'], 'F');
  next.close();
  expect((await target.event('gamepad_up'))['key'], 'F');
}

Future<void> _verifyXbox(PcSession connection) async {
  if (Platform.environment['PC_POWER_VERIFY_GAMEPAD_XBOX'] != '1') return;
  Future<List<Map<String, dynamic>>> inputStates() async {
    final probe = await Process.run('powershell.exe', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      'test/support/xbox_state.ps1',
    ]);
    expect(probe.exitCode, 0, reason: '${probe.stderr}');
    return (jsonDecode(probe.stdout as String) as List)
        .cast<Map<String, dynamic>>();
  }

  final existing = (await inputStates()).map((state) => state['index']).toSet();
  expect(existing.length, lessThan(4), reason: 'No free XInput slot');
  final gamepad = (connection as GamepadSource).openGamepad()!;
  addTearDown(gamepad.close);
  await gamepad.start(GamepadMode.xbox);
  final report = const GamepadReport()
      .button(GamepadButton.a, true)
      .button(GamepadButton.rt, true)
      .stick(right: false, x: 1, y: 0);
  gamepad.update(report);
  final keepalive = Timer.periodic(
    const Duration(milliseconds: 100),
    (_) => gamepad.update(report),
  );
  int? slot;
  try {
    final connected = (await inputStates())
        .where((device) => !existing.contains(device['index']))
        .single;
    slot = connected['index'] as int;
    expect(connected['buttons'], 0x1000);
    expect(connected['lx'], 32767);
    expect(connected['rt'], 255);
  } finally {
    keepalive.cancel();
    gamepad.close();
  }
  final released = await inputStates();
  expect(released.any((state) => state['index'] == slot), isFalse);
}

Future<void> _verifyCoop(
  PcSession firstSession,
  _Host host,
  NearbyPc pc,
) async {
  if (Platform.environment['PC_POWER_VERIFY_COOP'] != '1') return;
  final secondTrust = _MemoryTrust();
  final second = _Client(
    LanConnection(trust: secondTrust, phoneName: () async => 'Second Android'),
    pc,
  );
  addTearDown(second.close);
  final code = await second.next(ConnectionPhase.compareCode);
  final status = await host.status(
    (event) => (event['pending'] as Map?)?['code'] == code.code,
  );
  final pair = status['pending'] as Map;
  second.session.confirmCode();
  await second.next(ConnectionPhase.awaitingApproval);
  await host.send('approve', {'requestId': pair['id']});
  expect(
    (await second.next(ConnectionPhase.connected)).gamepadCoopAvailable,
    isTrue,
  );

  Future<Map<int, Map<String, dynamic>>> slots() async {
    final result = await Process.run('powershell.exe', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      'test/support/xbox_state.ps1',
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return {
      for (final item
          in (jsonDecode(result.stdout as String) as List)
              .cast<Map<String, dynamic>>())
        (item['index'] as int) + 1: item,
    };
  }

  final origin = await slots();
  expect(
    origin.length,
    lessThanOrEqualTo(2),
    reason: 'Two free Xbox slots are required.',
  );
  final one = (firstSession as GamepadSource).openGamepad()!;
  final two = (second.session as GamepadSource).openGamepad()!;
  addTearDown(one.close);
  addTearDown(two.close);
  final onePlayer = await one.start(GamepadMode.xbox);
  expect(onePlayer, isNotNull);
  final oneReport = const GamepadReport().button(GamepadButton.a, true);
  one.update(oneReport);
  final oneTimer = Timer.periodic(
    const Duration(milliseconds: 100),
    (_) => one.update(oneReport),
  );
  Timer? twoTimer;
  int? twoPlayer;
  var twoReport = const GamepadReport().button(GamepadButton.b, true);
  try {
    twoPlayer = await two.start(GamepadMode.xbox);
    expect(twoPlayer, isNotNull);
    expect(twoPlayer, isNot(onePlayer));
    two.update(twoReport);
    twoTimer = Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => two.update(twoReport),
    );
    final together = await slots();
    expect(together[onePlayer]?['buttons'], 0x1000);
    expect(together[twoPlayer]?['buttons'], 0x2000);
    oneTimer.cancel();
    one.close();
    twoReport = const GamepadReport().button(GamepadButton.x, true);
    two.update(twoReport);
    var remaining = await slots();
    final deadline = Stopwatch()..start();
    while ((remaining.containsKey(onePlayer) ||
            remaining[twoPlayer]?['buttons'] != 0x4000) &&
        deadline.elapsed < const Duration(seconds: 3)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      remaining = await slots();
    }
    expect(remaining[onePlayer], isNull);
    expect(
      remaining[twoPlayer]?['buttons'],
      0x4000,
      reason: 'XInput slots after Player $onePlayer left: $remaining',
    );
  } finally {
    oneTimer.cancel();
    twoTimer?.cancel();
    one.close();
    two.close();
  }
  expect((await slots())[twoPlayer], isNull);
  await second.close();
  await host.send('revoke', {'clientId': secondTrust.records[pc.id]!.clientId});
}

Future<void> _verifyQuickTrackpad(PcSession session, _Host host) async {
  if (Platform.environment['PC_POWER_VERIFY_TRACKPAD'] != '1') return;
  final target = await _InputTarget.open(trackpad: true);
  final pad = (session as QuickTrackpadSource).openQuickTrackpad()!;
  final ready = Completer<DesktopSelection>();
  final stopped = Completer<String>();
  var frames = 0;
  final listener = pad.updates.listen((event) {
    if (event is DesktopSelection && !ready.isCompleted) ready.complete(event);
    if (event is DesktopFrame) frames++;
    if (event is DesktopEnded) {
      if (!ready.isCompleted) {
        ready.completeError(
          StateError('Quick trackpad could not start: ${event.code}'),
        );
      }
      if (!stopped.isCompleted) stopped.complete(event.code);
    }
  });
  try {
    pad.start();
    final selection = await ready.future.timeout(const Duration(seconds: 8));
    expect(selection.trackpadOnly, isTrue);
    expect(selection.quality, isNull);
    await host.status(
      (event) => (event['control'] as Map?)?['trackpad'] == true,
    );
    pad.relative(selection.generation, 8, 0);
    pad.click(selection.generation, MouseButton.left);
    final click = await target.event('edit_click');
    expect(click['x'], greaterThan(100));
    pad.write(selection.generation, 'quick trackpad test');
    final typed = await target.event(
      'text',
      matches: (event) => event['value'] == 'quick trackpad test',
    );
    expect(typed['value'], 'quick trackpad test');
    expect(frames, 0);
    await host.send('end_control');
    expect(
      await stopped.future.timeout(const Duration(seconds: 8)),
      'ended_by_host',
    );
  } finally {
    pad.close();
    await listener.cancel();
  }
}

Future<void> _verifyClipboard(
  ClipboardSession phone,
  _Host host,
  String clientId,
) async {
  final text = 'https://example.test/é 🐈\n  ${'"' * 12000}\t';
  final incoming = phone.clipboardOffers.first.timeout(
    const Duration(seconds: 6),
  );
  await host.send('clipboard_send', {'clientId': clientId, 'text': text});
  final received = await incoming;
  expect(received.text, text);
  phone.acknowledgeClipboard(received.id, 'pending');
  await host.status(
    (event) => (event['clipboardDelivery'] as Map?)?['status'] == 'pending',
  );
  phone.acknowledgeClipboard(received.id, 'copied');
  await host.status(
    (event) => (event['clipboardDelivery'] as Map?)?['status'] == 'copied',
  );
  await expectLater(
    phone.sendClipboard('embedded\u0000null'),
    throwsA(
      isA<ClipboardFailure>().having(
        (error) => error.code,
        'code',
        'invalid_text',
      ),
    ),
  );
  if (Platform.environment['PC_POWER_VERIFY_CLIPBOARD'] == '1') {
    Future<void> inspect(String flag) async {
      final checked = await Process.run('powershell.exe', [
        '-NoProfile',
        '-STA',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        'test/support/clipboard_target.ps1',
        flag,
      ]);
      expect(checked.exitCode, 0, reason: checked.stderr.toString());
    }

    await inspect('-CheckEmpty');
    await phone.sendClipboard(text);
    await inspect('-VerifyAndClear');
  }
}

Future<void> _verifyPresentation(QuickSession session) async {
  await expectLater(
    session.quickRequest('presentation', {'key': 'escape'}),
    throwsA(
      isA<QuickFailure>().having(
        (failure) => failure.code,
        'code',
        'invalid_request',
      ),
    ),
  );
  if (Platform.environment['PC_POWER_VERIFY_PRESENTATION'] != '1') return;
  final target = await _InputTarget.open(presentation: true);
  for (final (command, key) in [
    ('next', 'Right'),
    ('previous', 'Left'),
    ('toggle_blank', 'B'),
    ('toggle_blank', 'B'),
  ]) {
    expect(
      await session.quickRequest('presentation', {'key': command}),
      isEmpty,
    );
    expect((await target.event('presentation_key'))['key'], key);
  }
  await target.close();
}

Future<String> _verifyQuick(
  QuickSession quick,
  _Host host,
  Directory directory,
  String clientId,
) async {
  const launchId = 'fbac175f-1f02-4afb-9365-84b791380f4c';
  expect((await quick.quickRequest('catalog'))['favorites'], isEmpty);
  expect(
    (await quick.quickRequest('startup', {'launchId': launchId}))['skipped'],
    isTrue,
  );
  final missing = File.fromUri(directory.uri.resolve('Missing favorite.exe'));
  await missing.writeAsString('fixture only');
  await host.send('quick_add', {'path': missing.path});
  final local =
      (await host.status(
            (status) => ((status['quickActions'] as Map)['favorites'] as List)
                .isNotEmpty,
          ))['quickActions']
          as Map;
  final favorite = (local['favorites'] as List).single as Map;
  final appId = favorite['id'] as String;
  expect(favorite['path'], missing.path);
  final remote = (await quick.quickRequest('catalog'))['favorites'] as List;
  expect(remote.single, {
    'id': appId,
    'name': 'Missing favorite',
    'inRoutine': false,
  });
  await expectLater(
    quick.quickRequest('launch', {'path': missing.path}),
    throwsA(
      isA<QuickFailure>().having(
        (failure) => failure.code,
        'code',
        'invalid_request',
      ),
    ),
  );
  await expectLater(
    quick.quickRequest('launch', {
      'appId': 'f904c0c6-525a-45ea-8894-a92b3cab6bfd',
    }),
    throwsA(
      isA<QuickFailure>().having(
        (failure) => failure.code,
        'code',
        'favorite_missing',
      ),
    ),
  );
  await missing.delete();
  await host.send('quick_include', {'appId': appId, 'included': true});
  await host.status(
    (status) =>
        ((status['quickActions'] as Map)['favorites'] as List)
            .single['inRoutine'] ==
        true,
  );
  await host.send('quick_startup', {
    'startup': {'mode': 'android', 'clientId': clientId},
  });
  await host.status(
    (status) => (status['quickActions'] as Map)['startup']['mode'] == 'android',
  );
  final startup = await quick.quickRequest('startup', {'launchId': launchId});
  expect((startup['results'] as List).single['opened'], isFalse);
  expect(
    (await quick.quickRequest('startup', {'launchId': launchId}))['skipped'],
    isTrue,
  );
  final manual = await quick.quickRequest('routine');
  expect((manual['results'] as List).single['name'], 'Missing favorite');

  if (Platform.environment['PC_POWER_VERIFY_MEDIA'] == '1') {
    await quick.quickRequest('media', {'key': MediaAction.mute.key});
    await Future<void>.delayed(const Duration(milliseconds: 700));
    await quick.quickRequest('media', {'key': MediaAction.mute.key});
  }

  if (Platform.environment['PC_POWER_VERIFY_QUICK'] == '1') {
    final marker = File.fromUri(directory.uri.resolve('routine-marker.txt'));
    final shortcut = File.fromUri(directory.uri.resolve('Quick test app.lnk'));
    final created = await Process.run('powershell.exe', [
      '-NoProfile',
      '-WindowStyle',
      'Hidden',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      'test/support/quick_launch_target.ps1',
      '-Marker',
      marker.path,
      '-Shortcut',
      shortcut.path,
    ]);
    expect(created.exitCode, 0, reason: created.stderr.toString());
    await host.send('quick_add', {'path': shortcut.path});
    final status = await host.status(
      (status) =>
          ((status['quickActions'] as Map)['favorites'] as List).length == 2,
    );
    final added = ((status['quickActions'] as Map)['favorites'] as List).last;
    final secondId = added['id'] as String;
    await host.send('quick_include', {'appId': secondId, 'included': true});
    await host.status(
      (status) =>
          ((status['quickActions'] as Map)['favorites'] as List)
              .last['inRoutine'] ==
          true,
    );
    final result = await quick.quickRequest('routine');
    expect((result['results'] as List).map((app) => app['opened']), [
      false,
      true,
    ]);
    for (var attempt = 0; attempt < 30 && !await marker.exists(); attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    expect(await marker.readAsLines(), ['launched']);
    await host.send('quick_startup', {
      'startup': {'mode': 'windows'},
    });
    await host.status(
      (status) =>
          (status['quickActions'] as Map)['startup']['mode'] == 'windows',
    );
    await host.send('quick_desktop_opened');
    for (
      var attempt = 0;
      attempt < 30 && (await marker.readAsLines()).length < 2;
      attempt++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    expect(await marker.readAsLines(), ['launched', 'launched']);
    await host.send('quick_desktop_opened');
    await host.send('quick_remove', {'appId': secondId});
    await host.status(
      (status) =>
          ((status['quickActions'] as Map)['favorites'] as List).length == 1,
    );
    expect(await marker.readAsLines(), ['launched', 'launched']);
  }
  return appId;
}

Future<void> _verifyBarcode(
  BarcodeSession barcode,
  _Host host,
  String clientId,
) async {
  final target = await _InputTarget.open();
  await host.send('barcode_settings', {'clientId': clientId, 'suffix': 'tab'});
  await host.status(
    (event) => (event['barcodeReceiver'] as Map?)?['suffix'] == 'tab',
  );
  const id = 'fa694214-f922-4b36-b684-1d61a2dc5236';
  const value = '  0012345 café 🐈  ';
  expect(await barcode.sendBarcode(id, value), ScanDelivery.typed);
  await target.event('text', matches: (event) => event['value'] == value);
  await target.event('next_focus');

  expect(await barcode.sendBarcode(id, value), ScanDelivery.typed);
  await host.send('barcode_settings', {
    'clientId': clientId,
    'suffix': 'enter',
  });
  await host.status(
    (event) => (event['barcodeReceiver'] as Map?)?['suffix'] == 'enter',
  );
  expect(
    await barcode.sendBarcode('722d5041-351b-4a65-951a-94181b60441d', '00022'),
    ScanDelivery.typed,
  );
  expect((await target.event('next_enter'))['value'], '00022');
  await host.send('barcode_settings', {'clientId': null});
  await host.status((event) => event['barcodeReceiver'] == null);
  expect(
    await barcode.sendBarcode('2e34e59a-0220-4ac0-902d-73395d8024eb', '1024'),
    ScanDelivery.receiverDisabled,
  );
}

Future<void> _verifyFiles(
  PcSession session,
  _Host host,
  Directory directory,
  String clientId,
) async {
  final files = session as FilesConnection;
  expect(files.filesAvailable, isTrue);
  final received = await Directory.fromUri(
    directory.uri.resolve('received/'),
  ).create();
  await host.send('files_settings', {'directory': received.path});
  await host.status(
    (update) => (update['filesDirectory'] as String).endsWith('received'),
  );
  final original = File.fromUri(received.uri.resolve('notes.bin'));
  await original.writeAsString('keep the original');
  final body = List<int>.generate(fileChunk + 321, (index) => index % 251);
  final hash = sha256.convert(body).toString();
  const id = 'cb0d0222-f266-4dae-bec4-57ebbabbccca';
  final firstSocket = await files.openFiles('files_put', fileId: id);
  final first = FileWire(firstSocket);
  void offer(FileWire wire) => wire.send('files_put', {
    'id': id,
    'name': 'notes.bin',
    'size': body.length,
  });
  offer(first);
  expect((await first.message('files_ready'))['offset'], 0);
  firstSocket.add(body.sublist(0, fileChunk));
  expect((await first.message('files_ack'))['offset'], fileChunk);
  await first.close();
  await host.status(
    (update) => (update['files'] as List).any(
      (item) => item['id'] == id && item['status'] == 'queued',
    ),
  );

  final resumedSocket = await files.openFiles('files_put', fileId: id);
  final resumed = FileWire(resumedSocket);
  offer(resumed);
  expect((await resumed.message('files_ready'))['offset'], fileChunk);
  resumedSocket.add(body.sublist(fileChunk));
  expect((await resumed.message('files_ack'))['offset'], body.length);
  resumed.send('files_finish', {'sha256': hash});
  await resumed.message('files_complete');
  await resumed.close();
  expect(
    await File.fromUri(
      received.uri.resolve('notes%20%281%29.bin'),
    ).readAsBytes(),
    orderedEquals(body),
  );
  expect(await original.readAsString(), 'keep the original');

  final source = File.fromUri(directory.uri.resolve('send-no-extension'));
  await source.writeAsBytes(body);
  await host.send('files_queue', {
    'clientId': clientId,
    'paths': [source.path],
  });
  await host.status(
    (update) => (update['files'] as List).any(
      (item) => item['name'] == 'send-no-extension',
    ),
  );
  final listing = FileWire(await files.openFiles('files_list'));
  listing.send('files_list');
  final next = (await listing.message('files_list'))['next'] as Map;
  await listing.close();
  const existing = 73;
  final download = FileWire(
    await files.openFiles('files_get', fileId: next['id'] as String),
  );
  download.send('files_get', {'id': next['id'], 'offset': existing});
  expect((await download.message('files_ready'))['offset'], existing);
  final downloaded = body.sublist(0, existing);
  while (downloaded.length < body.length) {
    downloaded.addAll(await download.read() as List<int>);
    download.send('files_ack', {'offset': downloaded.length});
  }
  expect((await download.message('files_finish'))['sha256'], hash);
  download.send('files_commit');
  await download.message('files_complete');
  await download.close();
  expect(downloaded, orderedEquals(body));
}

Future<void> _verifyAudio(
  PcSession connection,
  _Host host,
  Directory directory,
) async {
  const channel = MethodChannel('pc_power/remote_audio');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final started = <String>[];
  final stopped = <String>[];
  final waveform = Completer<void>();
  messenger.setMockMethodCallHandler(channel, (call) async {
    final args = call.arguments as Map;
    final id = args['id'] as String;
    switch (call.method) {
      case 'start':
        expect(args['rate'] as int, inInclusiveRange(8000, 192000));
        started.add(id);
      case 'write':
        final pcm = args['pcm'] as Uint8List;
        expect(pcm.length % 4, 0);
        if (!waveform.isCompleted && pcm.any((value) => value != 0)) {
          waveform.complete();
        }
      case 'stop':
        stopped.add(id);
    }
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

  final desktop = (connection as RemoteDesktopSource).openDesktop()!;
  final audio = desktop as DesktopAudioTransport;
  final selected = Completer<void>();
  final ended = Completer<void>();
  final lastEvents = <String>[];
  final subscription = desktop.updates.listen((event) {
    if (event is DesktopFrame) {
      desktop.acknowledge(event.sequence);
    } else {
      lastEvents.add(switch (event) {
        DesktopNotice(:final code) => code,
        DesktopEnded(:final code) => code,
        _ => event.runtimeType.toString(),
      });
    }
    if (event is DesktopSelection && !selected.isCompleted) selected.complete();
    if (event is DesktopEnded) {
      if (!selected.isCompleted) {
        selected.completeError(
          StateError('Remote viewer could not start: ${event.code}'),
        );
      }
      if (!ended.isCompleted) ended.complete();
    }
  });
  addTearDown(() async {
    desktop.close();
    await subscription.cancel();
  });
  Future<void> waitAudio(DesktopAudioState expected) async {
    if (audio.audioState.value == expected) return;
    final done = Completer<void>();
    void check() {
      final state = audio.audioState.value;
      if (done.isCompleted) return;
      if (state == expected) {
        done.complete();
      } else if (state == DesktopAudioState.failed) {
        done.completeError(StateError('The audio stream failed'));
      }
    }

    audio.audioState.addListener(check);
    try {
      await done.future.timeout(const Duration(seconds: 14));
    } finally {
      audio.audioState.removeListener(check);
    }
  }

  desktop.start();
  await selected.future.timeout(
    const Duration(seconds: 8),
    onTimeout: () =>
        fail('No desktop state arrived before starting the audio test'),
  );
  await host.status((event) => event['control'] != null);
  expect(audio.audioState.value, DesktopAudioState.off);
  expect(started, isEmpty);
  audio.toggleAudio();
  await waitAudio(DesktopAudioState.playing);
  final file = await _writeTestTone(directory);
  final escaped = file.path.replaceAll("'", "''");
  final playback = await Process.run('powershell.exe', [
    '-NoProfile',
    '-NonInteractive',
    '-Command',
    "[System.Media.SoundPlayer]::new('$escaped').PlaySync()",
  ]);
  expect(playback.exitCode, 0, reason: '${playback.stderr}');
  await waveform.future.timeout(
    const Duration(seconds: 4),
    onTimeout: () =>
        fail('No Windows PCM reached the Android playback adapter'),
  );
  audio.toggleAudio();
  expect(audio.audioState.value, DesktopAudioState.off);
  await Future<void>.delayed(const Duration(milliseconds: 100));
  expect(stopped, [started.single]);
  expect(ended.isCompleted, isFalse);
  audio.toggleAudio();
  await waitAudio(DesktopAudioState.playing);
  expect(started, hasLength(2));
  expect(started[0], isNot(started[1]));

  await host.send('end_control');
  await host.status((event) => event['control'] == null);
  await ended.future.timeout(
    const Duration(seconds: 8),
    onTimeout: () => fail(
      'No desktop-ended event arrived after Windows ended control. Events: $lastEvents, audio: ${audio.audioState.value}',
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 100));
  expect(stopped, started);
  expect(audio.audioState.value, DesktopAudioState.unavailable);
  await subscription.cancel();
}

Future<File> _writeTestTone(Directory directory) async {
  const rate = 48000;
  const frames = rate ~/ 2;
  final bytes = ByteData(44 + frames * 2);
  void tag(int start, String text) {
    for (var i = 0; i < text.length; i++) {
      bytes.setUint8(start + i, text.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  bytes.setUint32(4, bytes.lengthInBytes - 8, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  bytes.setUint32(16, 16, Endian.little);
  bytes.setUint16(20, 1, Endian.little);
  bytes.setUint16(22, 1, Endian.little);
  bytes.setUint32(24, rate, Endian.little);
  bytes.setUint32(28, rate * 2, Endian.little);
  bytes.setUint16(32, 2, Endian.little);
  bytes.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  bytes.setUint32(40, frames * 2, Endian.little);
  for (var i = 0; i < frames; i++) {
    final sample = (sin(pi * 2 * 523 * i / rate) * 2000).round();
    bytes.setInt16(44 + i * 2, sample, Endian.little);
  }
  return File.fromUri(
    directory.uri.resolve('test-tone.wav'),
  ).writeAsBytes(bytes.buffer.asUint8List());
}

Future<void> _verifyCapture(
  PcSession connection,
  _Host host, {
  _Client? activeClient,
}) async {
  final desktop = (connection as RemoteDesktopSource).openDesktop()!;
  final updates = StreamIterator(desktop.updates);
  addTearDown(updates.cancel);
  addTearDown(desktop.close);

  Future<T> next<T extends DesktopEvent>([bool Function(T)? accept]) async {
    while (await updates.moveNext().timeout(
      const Duration(seconds: 8),
      onTimeout: () {
        fail('Timed out waiting for desktop event ${T.toString()}');
      },
    )) {
      final event = updates.current;
      if (event is T && (accept == null || accept(event))) return event;
      if (event is DesktopFrame) desktop.acknowledge(event.sequence);
      if (event is DesktopEnded) {
        fail('Control ended while testing: ${event.code}');
      }
    }
    fail('No ${T.toString()} received from the control session.');
  }

  desktop.start();
  final first = await next<DesktopSelection>((event) => event.selected != null);
  expect(first.displays, isNotEmpty);
  final picture = await next<DesktopFrame>(
    (frame) => frame.generation == first.generation,
  );
  expect(picture.jpeg.take(2), [0xff, 0xd8]);
  expect(first.quality, StreamQuality.balanced);
  final target = activeClient == null ? null : await _InputTarget.open();
  if (target != null) {
    await target.verifyInput(desktop, first.generation);
  }
  final secondUnacknowledged = await next<DesktopFrame>();
  var thirdArrived = false;
  final nextFrame = next<DesktopFrame>().then((frame) {
    thirdArrived = true;
    return frame;
  });
  await Future<void>.delayed(const Duration(milliseconds: 450));
  final respectedWindow = !thirdArrived;
  desktop.acknowledge(picture.sequence);
  final resumed = await nextFrame;
  expect(
    respectedWindow,
    isTrue,
    reason: 'More than two frames were in flight',
  );
  expect(resumed.sequence, greaterThan(secondUnacknowledged.sequence));
  desktop.acknowledge(secondUnacknowledged.sequence);
  desktop.acknowledge(resumed.sequence);
  var generation = first.generation;
  for (final quality in [StreamQuality.sharp, StreamQuality.fast]) {
    desktop.setQuality(quality);
    final updated = await next<DesktopSelection>(
      (event) => event.quality == quality,
    );
    expect(updated.generation, greaterThan(generation));
    generation = updated.generation;
    final frame = await next<DesktopFrame>(
      (frame) => frame.generation == updated.generation,
    );
    expect(frame.jpeg.take(2), [0xff, 0xd8]);
    desktop.acknowledge(frame.sequence);
  }
  if (target != null) {
    await target.verifyInput(desktop, generation, expectedPrefix: 'test');
    desktop.click(
      first.generation,
      MouseButton.left,
      position: target.panel,
      clickId: 90,
    );
    desktop.click(
      generation,
      MouseButton.left,
      position: target.edit,
      clickId: 91,
    );
    final focus = await next<DesktopFocus>();
    expect(focus.clickId, 91);
    expect(focus.editable, isTrue);
    final soak = Stopwatch()..start();
    var frames = 0;
    while (soak.elapsed < const Duration(seconds: 26)) {
      final frame = await next<DesktopFrame>();
      desktop.acknowledge(frame.sequence);
      frames++;
    }
    expect(
      frames,
      greaterThan(26),
      reason: 'Live frames stalled during the soak',
    );
    connection.test();
    await activeClient!.until((update) => update.roundTrip != null);
    await target.verifyInput(desktop, generation, expectedPrefix: 'testtest');
    desktop.press(generation, target.panel);
    await target.button('down', 'Left');
    desktop.relative(generation, 24, 0);
    await target.event('move', matches: (event) => (event['x'] as int) > 140);
    await host.send('end_control');
    expect((await next<DesktopEnded>()).code, 'ended_by_host');
    await target.button('up', 'Left');
    await updates.cancel();
    return;
  }
  final other = first.displays
      .where((display) => display.id != first.selected)
      .firstOrNull;
  if (other != null) {
    desktop.select(other.id);
    final second = await next<DesktopSelection>(
      (event) => event.selected == other.id,
    );
    expect(second.generation, greaterThan(first.generation));
    final nextFrame = await next<DesktopFrame>(
      (frame) => frame.generation == second.generation,
    );
    expect(nextFrame.jpeg.take(2), [0xff, 0xd8]);
    desktop.acknowledge(nextFrame.sequence);
  }
  await host.send('end_control');
  expect((await next<DesktopEnded>()).code, 'ended_by_host');
  await updates.cancel();
}

class _InputTarget {
  _InputTarget(this._process, this._events, this.panel, this.edit);

  final Process _process;
  final StreamIterator<String> _events;
  final DesktopPoint panel;
  final DesktopPoint edit;

  static Future<_InputTarget> open({
    bool presentation = false,
    bool gamepad = false,
    bool trackpad = false,
  }) async {
    final process = await Process.start('powershell.exe', [
      '-NoProfile',
      '-WindowStyle',
      'Hidden',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      'test/support/remote_input_target.ps1',
      if (presentation) '-PresentationKeys',
      if (gamepad) '-GamepadKeys',
      if (trackpad) '-TrackpadInput',
    ]);
    final events = StreamIterator(
      process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    final errors = process.stderr.transform(utf8.decoder).join();
    addTearDown(() async {
      process.kill();
      await process.exitCode;
      await events.cancel();
    });
    if (!await events.moveNext().timeout(const Duration(seconds: 8))) {
      fail('Windows input test window failed to start: ${await errors}');
    }
    final ready = jsonDecode(events.current) as Map;
    expect(ready['type'], 'ready');
    if (gamepad) {
      expect(
        ready['foreground'],
        isTrue,
        reason: 'The disposable game test window must have focus',
      );
    }
    DesktopPoint point(String key) {
      final value = ready[key] as Map;
      return (
        x: (value['x'] as num).toDouble(),
        y: (value['y'] as num).toDouble(),
      );
    }

    return _InputTarget(process, events, point('panel'), point('edit'));
  }

  Future<Map<String, dynamic>> event(
    String type, {
    bool Function(Map<String, dynamic>)? matches,
  }) async {
    while (await _events.moveNext().timeout(
      const Duration(seconds: 4),
      onTimeout: () =>
          fail('Input target did not receive $type (PID ${_process.pid}).'),
    )) {
      final event = jsonDecode(_events.current) as Map<String, dynamic>;
      if (event['type'] == type && (matches == null || matches(event))) {
        return event;
      }
    }
    fail('Input target exited while waiting for $type (PID ${_process.pid}).');
  }

  Future<void> close() async {
    _process.kill();
    await _process.exitCode;
    await _events.cancel();
  }

  Future<void> button(String type, String button) async {
    await event(type, matches: (event) => event['button'] == button);
  }

  Future<void> verifyInput(
    RemoteDesktopTransport desktop,
    int generation, {
    String expectedPrefix = '',
  }) async {
    desktop.move(generation, panel);
    await event(
      'move',
      matches: (event) => ((event['x'] as int) - 130).abs() <= 4,
    );
    desktop.relative(generation, 24, 0);
    await event('move', matches: (event) => (event['x'] as int) > 140);
    desktop.click(generation, MouseButton.right);
    await button('down', 'Right');
    await button('up', 'Right');
    desktop.click(generation, MouseButton.left, position: edit);
    desktop.write(generation, 'testx');
    desktop.key(generation, RemoteKey.backspace);
    final expected = '${expectedPrefix}test';
    Map<String, dynamic> change;
    do {
      change = await event('text');
    } while (change['value'] != '${expected}x');
    expect((await event('text'))['value'], expected);
  }
}

class _Host {
  _Host(this.process)
    : _lines = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      ) {
    process.stderr.drain<void>().ignore();
  }

  final Process process;
  final StreamIterator<String> _lines;
  bool _closed = false;
  String? _lastCommand;

  static Future<_Host> launch(String exe, Directory state, int port) async {
    final process = await Process.start(
      exe,
      const [],
      environment: {
        'PC_POWER_STATE_DIR': state.path,
        'PC_POWER_TEST_PORT': '$port',
      },
    );
    final host = _Host(process);
    try {
      await host.status((_) => true);
      return host;
    } catch (_) {
      await host.close();
      rethrow;
    }
  }

  Future<void> send(
    String type, [
    Map<String, dynamic> fields = const {},
  ]) async {
    _lastCommand = type;
    process.stdin.writeln(jsonEncode({'v': 1, 'type': type, ...fields}));
    await process.stdin.flush();
  }

  Future<Map<String, dynamic>> status(
    bool Function(Map<String, dynamic>) matches,
  ) async {
    Map<String, dynamic>? last;
    while (await _lines.moveNext().timeout(
      const Duration(seconds: 8),
      onTimeout: () => throw TimeoutException(
        'Host did not publish the expected status after $_lastCommand. Last status was $last',
      ),
    )) {
      final message = jsonDecode(_lines.current) as Map<String, dynamic>;
      if (message['type'] == 'error') {
        fail('Rust host error: ${message['message']}');
      }
      if (message['type'] == 'status') {
        last = message;
        if (matches(message)) return message;
      }
    }
    fail('The Rust host closed unexpectedly');
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await process.stdin.close();
      await process.exitCode.timeout(const Duration(seconds: 3));
    } catch (_) {
      process.kill();
      await process.exitCode;
    } finally {
      await _lines.cancel();
    }
  }
}

class _Client {
  _Client(LanConnection repository, NearbyPc pc)
    : session = repository.sessionFor(pc) {
    _events = StreamIterator(session.updates);
    session.start();
  }
  final PcSession session;
  late final StreamIterator<ConnectionUpdate> _events;

  Future<ConnectionUpdate> next(ConnectionPhase phase) =>
      until((update) => update.phase == phase, description: phase.name);

  Future<ConnectionUpdate> until(
    bool Function(ConnectionUpdate) matches, {
    String description = 'test round trip',
  }) async {
    ConnectionUpdate? last;
    while (await _events.moveNext().timeout(
      const Duration(seconds: 8),
      onTimeout: () => throw TimeoutException(
        'Expected $description. Last connection state was ${last?.phase} (${last?.detail})',
      ),
    )) {
      last = _events.current;
      if (matches(last)) return last;
      if (_events.current.phase == ConnectionPhase.disconnected) {
        fail('Unexpected disconnect: ${_events.current.detail}');
      }
    }
    fail('The connection stopped before delivering an update');
  }

  Future<void> close() async {
    await _events.cancel();
    await session.close();
  }
}

class _MemoryTrust implements TrustStore {
  final records = <String, PairedPc>{};

  @override
  Future<PairedPc?> read(String hostId) async => records[hostId];

  @override
  Future<void> save(String hostId, PairedPc pc) async {
    records[hostId] = pc;
  }

  @override
  Future<void> forget(String hostId) async {
    records.remove(hostId);
  }
}
