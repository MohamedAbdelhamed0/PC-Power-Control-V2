import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../barcode/domain/barcode_receiver.dart';
import '../../clipboard/domain/clipboard_delivery.dart';
import '../../quick/domain/quick_settings.dart';
import '../domain/host.dart';

class ProcessHost
    implements HostRepository, HostFiles, HostQuickActions, HostClipboard {
  static const _window = MethodChannel('pc_power/windows_settings');
  bool _hosting = false;
  bool _startupSent = false;

  void _notifyHosting(bool value) {
    if (_hosting == value) return;
    _hosting = value;
    unawaited(
      _window
          .invokeMethod<void>('hostingChanged', value)
          .catchError((Object _) {}),
    );
  }

  final _events = StreamController<HostEvent>.broadcast();
  Process? _process;
  bool _closed = false;
  String? _startingError;
  Future<void>? _opening;

  @override
  Stream<HostEvent> get events => _events.stream;

  @override
  Future<void> open() async {
    if (_closed || _process != null) return;
    final opening = _opening ??= _launch();
    try {
      await opening;
    } finally {
      if (identical(_opening, opening)) _opening = null;
    }
  }

  Future<void> _launch() async {
    final directory = File(Platform.resolvedExecutable).parent;
    final host = File.fromUri(directory.uri.resolve('pc_power_host.exe'));
    if (!await host.exists()) {
      throw const FileSystemException(
        'The Rust host is missing from the Windows app folder.',
      );
    }
    final process = await Process.start(
      host.path,
      const [],
      workingDirectory: directory.path,
    );
    if (_closed) {
      process.kill();
      return;
    }

    _startingError = null;
    _process = process;
    final stdoutDone = Completer<void>();
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            if (identical(_process, process)) _receive(line);
          },
          onError: (Object error) {
            if (identical(_process, process)) {
              _events.add(
                const HostFailed('The Rust host returned unreadable data.'),
              );
            }
          },
          onDone: stdoutDone.complete,
        );
    process.stderr.drain<void>().ignore();
    unawaited(
      process.exitCode.then((code) async {
        await stdoutDone.future;
        if (!identical(_process, process)) return;
        _process = null;
        _notifyHosting(false);
        if (!_closed) {
          _events.add(
            HostFailed(
              _startingError ?? 'The Windows host closed (exit $code).',
              exited: true,
            ),
          );
        }
      }),
    );
  }

  void _receive(String line) {
    try {
      final event = jsonDecode(line) as Map<String, dynamic>;
      if (event['v'] != 1) {
        _events.add(
          const HostFailed(
            'The desktop app and Rust host use different protocol versions.',
          ),
        );
        return;
      }
      if (event['type'] == 'error') {
        final message = event['message'] as String;
        _startingError = message;
        _events.add(HostFailed(message));
        return;
      }
      if (event['type'] != 'status') return;
      final phones = (event['phones'] as List).cast<Map<String, dynamic>>();
      final pending = event['pending'] as Map<String, dynamic>?;
      final control = event['control'] as Map<String, dynamic>?;
      final receiver = event['barcodeReceiver'] as Map<String, dynamic>?;
      final delivery = event['clipboardDelivery'] as Map<String, dynamic>?;
      final hosting = event['hosting'] as bool;
      final quick = event['quickActions'] as Map<String, dynamic>?;
      _notifyHosting(hosting);
      _startingError = null;
      _events.add(
        HostChanged(
          HostStatus(
            name: event['name'] as String,
            hosting: hosting,
            clipboardDelivery: delivery == null
                ? null
                : ClipboardDelivery(
                    delivery['phone'] as String,
                    delivery['status'] as String,
                  ),
            quickSettings: quick == null ? null : QuickSettings.fromJson(quick),
            barcodeReceiver: receiver == null
                ? null
                : BarcodeReceiver(
                    clientId: receiver['clientId'] as String,
                    suffix: BarcodeSuffix.values.byName(
                      receiver['suffix'] as String,
                    ),
                  ),
            files: [
              for (final file in event['files'] as List? ?? const [])
                HostFile.fromJson((file as Map).cast<String, Object?>()),
            ],
            filesReceive: event['filesReceive'] as bool? ?? true,
            filesDirectory: event['filesDirectory'] as String? ?? '',
            phones: [
              for (final phone in phones)
                PairedPhone(
                  id: phone['id'] as String,
                  name: phone['name'] as String,
                  connected: phone['connected'] as bool,
                  clipboard: phone['clipboard'] == true,
                ),
            ],
            pending: pending == null
                ? null
                : PairRequest(
                    id: pending['id'] as String,
                    phoneName: pending['phoneName'] as String,
                    code: pending['code'] as String,
                  ),
            lastTestPhone: event['lastTestPhone'] as String?,
            control: control == null
                ? null
                : ActiveControl(
                    phoneName: control['phoneName'] as String,
                    display: control['display'] as String?,
                    trackpad: control['trackpad'] == true,
                  ),
          ),
        ),
      );
      if (quick != null && !_startupSent) {
        _startupSent = true;
        unawaited(
          _send('quick_desktop_opened').catchError((Object error) {
            if (!_closed) _events.add(HostFailed(error.toString()));
          }),
        );
      }
    } catch (_) {
      _events.add(const HostFailed('The Rust host returned unreadable data.'));
    }
  }

  Future<void> _send(
    String command, [
    Map<String, Object?> fields = const {},
  ]) async {
    final process = _process;
    if (process == null) throw StateError('The Windows host is unavailable.');
    process.stdin.writeln(jsonEncode({'v': 1, 'type': command, ...fields}));
    await process.stdin.flush();
  }

  @override
  Future<void> quickCommand(
    String type, [
    Map<String, Object> fields = const {},
  ]) => _send(type, fields);

  @override
  Future<void> sendClipboard(String phoneId, String text) =>
      _send('clipboard_send', {'clientId': phoneId, 'text': text});

  @override
  Future<void> start() => _send('start');

  @override
  Future<void> stop() => _send('stop');

  @override
  Future<void> endControl() => _send('end_control');
  @override
  Future<void> setBarcodeReceiver(String? clientId, BarcodeSuffix suffix) =>
      _send('barcode_settings', {'clientId': clientId, 'suffix': suffix.name});

  @override
  Future<void> queueFiles(String clientId, List<String> paths) =>
      _send('files_queue', {'clientId': clientId, 'paths': paths});

  @override
  Future<void> cancelFile(String id) => _send('files_cancel', {'fileId': id});

  @override
  Future<void> setFilePreferences({bool? receive, String? directory}) =>
      _send('files_settings', {'receive': ?receive, 'directory': ?directory});

  @override
  Future<void> decide(String requestId, bool approve) =>
      _send(approve ? 'approve' : 'deny', {'requestId': requestId});

  @override
  Future<void> revoke(String clientId) =>
      _send('revoke', {'clientId': clientId});

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final process = _process;
    if (process != null) {
      try {
        await _send('quit');
        await process.stdin.close();
        await process.exitCode.timeout(const Duration(seconds: 3));
      } catch (_) {
        process.kill();
      }
    }
    await _events.close();
  }
}
