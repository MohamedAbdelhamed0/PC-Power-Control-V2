import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

import '../../barcode/domain/scan.dart';
import '../../clipboard/domain/clipboard_transfer.dart';
import '../../discovery/domain/discovery.dart';
import '../../files/domain/transfer.dart';
import '../../gamepad/data/gamepad_channel.dart';
import '../../gamepad/domain/gamepad.dart';
import '../../quick/domain/quick.dart';
import '../../remote_desktop/data/desktop_channel.dart';
import '../../remote_desktop/domain/desktop.dart';
import '../domain/connection.dart';
import 'protocol.dart';
import 'trust_store.dart';

class LanConnection implements ConnectionRepository {
  const LanConnection({required this.trust, required this.phoneName});

  final TrustStore trust;
  final Future<String> Function() phoneName;

  @override
  PcSession sessionFor(NearbyPc pc) => _LanSession(pc, trust, phoneName);

  @override
  Future<void> forget(String hostId) => trust.forget(hostId);
}

class _LanSession
    implements
        PcSession,
        RemoteDesktopSource,
        QuickTrackpadSource,
        GamepadSource,
        FilesConnection,
        BarcodeSession,
        QuickSession,
        ClipboardSession {
  _LanSession(this.pc, this.trust, this.phoneName);

  final NearbyPc pc;
  final TrustStore trust;
  final Future<String> Function() phoneName;
  final _events = StreamController<ConnectionUpdate>();
  final _pings = <int, (Timer, Stopwatch?)>{};
  HttpClient? _client;
  WebSocket? _socket;
  StreamIterator<dynamic>? _reader;
  Timer? _heartbeat;
  String? _code;
  bool _confirmed = false;
  bool _connected = false;
  bool _closed = false;
  Duration? _roundTrip;
  int _nextPing = 0;
  bool _desktopAvailable = false;
  bool _gamepadAvailable = false;
  bool _gamepadCoopAvailable = false;
  bool _trackpadAvailable = false;
  bool _barcodeAvailable = false;
  bool _quickAvailable = false;
  bool _clipboardAvailable = false;
  bool _presentationAvailable = false;
  final _clipboardOffers = StreamController<ClipboardOffer>.broadcast();
  final _clipboardReplies = <String, Completer<String>>{};
  final _quickReplies = <String, Completer<Map<String, dynamic>>>{};
  final _barcodeReplies = <String, Completer<ScanDelivery>>{};
  Uri? _endpoint;
  DesktopChannel? _desktop;
  GamepadChannel? _gamepad;
  final _fileTickets = <String, Completer<String>>{};
  @override
  bool filesAvailable = false;

  @override
  Stream<ConnectionUpdate> get updates => _events.stream;

  @override
  void start() => unawaited(_run());

  Future<void> _run() async {
    try {
      if (pc.version != protocolVersion) {
        throw const ProtocolFailure('incompatible_version');
      }
      final saved = await _storage(() => trust.read(pc.id));
      final clientId = saved?.clientId ?? const Uuid().v4();
      final name = await phoneName();
      if (_closed) return;
      final fingerprint = await _open(saved?.fingerprint);
      if (_closed) return;

      _send('hello', {
        'hostId': pc.id,
        'clientId': clientId,
        'clientName': name,
        'clipboard': true,
        if (saved != null) 'token': saved.token,
      });
      final ready = saved == null
          ? await _pair(PairingTranscript(fingerprint, pc.id, clientId))
          : await _expect('ready');
      if (_closed) return;
      _desktopAvailable = ready['desktop'] == true;
      _gamepadAvailable = ready['gamepad'] == true;
      _gamepadCoopAvailable = ready['gamepadCoop'] == true;
      _trackpadAvailable = ready['trackpad'] == true;
      filesAvailable = ready['files'] == true;
      _barcodeAvailable = ready['barcode'] == true;
      _quickAvailable = ready['quick'] == true;
      _clipboardAvailable = ready['clipboard'] == true;
      _presentationAvailable = ready['presentation'] == true;
      _connected = true;
      _emitConnected();
      _ping(false);
      _heartbeat = Timer.periodic(
        const Duration(seconds: 12),
        (_) => _ping(false),
      );
      while (!_closed) {
        final message = await _receive(timeout: const Duration(seconds: 30));
        if (message['type'] != 'pong') {
          if (message['type'] == 'clipboard_result') {
            _clipboardReplies
                .remove(message['id'])
                ?.complete(message['status'] as String? ?? 'unconfirmed');
            continue;
          }
          if (message['type'] == 'clipboard_offer' && _clipboardAvailable) {
            final id = message['id'];
            final data = message['text'];
            if (id is String && data is String) {
              _clipboardOffers.add(ClipboardOffer(id, data));
            }
            continue;
          }
          if (message['type'] == 'quick_result') {
            _quickReplies.remove(message['id'])?.complete(message);
            continue;
          }
          if (message['type'] == 'barcode_result') {
            _barcodeReplies
                .remove(message['id'])
                ?.complete(ScanDelivery.fromReply(message));
            continue;
          }
          if (message['type'] == 'files_ticket') {
            final ticket = message['ticket'];
            if (ticket is String) {
              _fileTickets.remove(message['id'])?.complete(ticket);
            }
            continue;
          }
          if ((message['type'] as String).startsWith('gamepad_')) {
            _gamepad?.receive(message);
            continue;
          }
          if ((message['type'] as String).startsWith('desktop_')) {
            _desktop?.receive(message);
            continue;
          }
          throw const ProtocolFailure('invalid_message');
        }
        final id = message['id'];
        if (id is! int) throw const ProtocolFailure('invalid_message');
        final ping = _pings.remove(id);
        if (ping == null) continue;
        ping.$1.cancel();
        if (ping.$2 case final stopwatch?) {
          _roundTrip = stopwatch.elapsed;
          _emitConnected();
        }
      }
    } on ProtocolFailure catch (error) {
      _fail(error.code);
    } on TimeoutException {
      _fail(
        _code != null && !_connected ? 'pair_timeout' : 'connection_timeout',
      );
    } catch (_) {
      _fail(_socket == null ? 'unreachable' : 'connection_closed');
    }
  }

  Future<T> _storage<T>(Future<T> Function() action) async {
    try {
      return await action();
    } catch (_) {
      throw const ProtocolFailure('storage_error');
    }
  }

  Future<String> _open(String? pin) async {
    var changed = false;
    for (final address in pc.addresses.take(4)) {
      if (_closed) break;
      String? fingerprint;
      final client = HttpClient(
        context: SecurityContext(withTrustedRoots: false),
      );
      client.connectionTimeout = const Duration(seconds: 3);
      client.findProxy = (_) => 'DIRECT';
      client.badCertificateCallback = (certificate, host, port) {
        if (host != address || port != pc.port) return false;
        final hash = sha256.convert(certificate.der).toString();
        if (pin != null && hash != pin) {
          changed = true;
          return false;
        }
        final now = DateTime.now();
        if (now.isBefore(certificate.startValidity) ||
            now.isAfter(certificate.endValidity)) {
          return false;
        }
        fingerprint = hash;
        return true;
      };
      _client = client;
      try {
        final uri = Uri(
          scheme: 'wss',
          host: address,
          port: pc.port,
          path: '/session',
        );
        final upgrading = WebSocket.connect(
          uri.toString(),
          customClient: client,
          compression: CompressionOptions.compressionOff,
        );
        final socket = await upgrading.timeout(
          const Duration(seconds: 5),
          onTimeout: () {
            unawaited(
              upgrading.then<void>((socket) async {
                await socket.close();
              }, onError: (_) {}),
            );
            throw TimeoutException('WebSocket upgrade');
          },
        );
        if (_closed || fingerprint == null) {
          unawaited(socket.close());
          throw const ProtocolFailure('unreachable');
        }
        _socket = socket;
        _reader = StreamIterator(socket);
        _endpoint = uri;
        final approvedPin = fingerprint!;
        client.badCertificateCallback = (certificate, host, port) {
          final now = DateTime.now();
          return host == address &&
              port == pc.port &&
              !now.isBefore(certificate.startValidity) &&
              !now.isAfter(certificate.endValidity) &&
              sha256.convert(certificate.der).toString() == approvedPin;
        };
        return approvedPin;
      } catch (_) {
        client.close(force: true);
        _client = null;
      }
    }
    throw ProtocolFailure(changed ? 'certificate_changed' : 'unreachable');
  }

  Future<Map<String, dynamic>> _pair(PairingTranscript transcript) async {
    await _expect('pair_required');
    final random = Random.secure();
    final phoneNonce = List<int>.generate(32, (_) => random.nextInt(256));
    _send('pair_begin', {
      'commitment': transcript.commitment('phone', phoneNonce),
    });
    final challenge = await _expect('pair_challenge');
    _send('pair_reveal', {'nonce': base64Encode(phoneNonce)});
    final reveal = await _expect('pair_compare');
    if (reveal['nonce'] is! String) {
      throw const ProtocolFailure('invalid_message');
    }
    final hostNonce = base64Decode(reveal['nonce'] as String);
    if (hostNonce.length != 32 ||
        transcript.commitment('host', hostNonce) != challenge['commitment']) {
      throw const ProtocolFailure('code_mismatch');
    }
    _code = transcript.comparisonCode(phoneNonce, hostNonce);
    _emit(ConnectionUpdate(ConnectionPhase.compareCode, code: _code));
    final approved = await _expect(
      'paired',
      timeout: const Duration(seconds: 65),
    );
    final token = approved['token'];
    if (!_confirmed ||
        token is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(token)) {
      throw const ProtocolFailure('invalid_message');
    }
    await _storage(
      () => trust.save(
        pc.id,
        PairedPc(transcript.clientId, transcript.fingerprint, token),
      ),
    );
    return approved;
  }

  Future<Map<String, dynamic>> _expect(
    String type, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final message = await _receive(timeout: timeout);
    if (message['type'] != type) throw const ProtocolFailure('invalid_message');
    return message;
  }

  Future<Map<String, dynamic>> _receive({required Duration timeout}) async {
    final reader = _reader!;
    if (!await reader.moveNext().timeout(timeout)) {
      throw const ProtocolFailure('connection_closed');
    }
    return decodeMessage(reader.current, authenticated: _connected);
  }

  void _send(String type, [Map<String, Object?> fields = const {}]) {
    _socket!.add(jsonEncode(encodeMessage(type, fields)));
  }

  @override
  void confirmCode() {
    if (_closed || _confirmed || _code == null) return;
    _confirmed = true;
    try {
      _send('pair_confirm');
      _emit(ConnectionUpdate(ConnectionPhase.awaitingApproval, code: _code));
    } catch (_) {
      _fail('connection_closed');
    }
  }

  @override
  void test() => _ping(true);

  @override
  Stream<ClipboardOffer> get clipboardOffers => _clipboardOffers.stream;

  @override
  void acknowledgeClipboard(String id, String status) {
    if (_closed || !_clipboardAvailable) return;
    try {
      _send('clipboard_ack', {'id': id, 'status': status});
    } catch (_) {
      // The connection can close while Android is copying text.
    }
  }

  @override
  Future<void> sendClipboard(String text) async {
    if (!_connected || _closed || !_clipboardAvailable) {
      throw const ClipboardFailure('unavailable');
    }
    if (!validClipboardText(text)) throw const ClipboardFailure('invalid_text');
    final id = const Uuid().v4();
    final receipt = _clipboardReplies[id] = Completer<String>();
    try {
      try {
        _send('clipboard_push', {'id': id, 'text': text});
      } catch (_) {
        throw const ClipboardFailure('unconfirmed');
      }
      final status = await receipt.future.timeout(
        const Duration(seconds: 8),
        onTimeout: () => 'unconfirmed',
      );
      if (status != 'copied') throw ClipboardFailure(status);
    } finally {
      _clipboardReplies.remove(id);
    }
  }

  @override
  Future<Map<String, dynamic>> quickRequest(
    String op, [
    Map<String, Object> fields = const {},
  ]) async {
    if (_closed || !_connected || !_quickAvailable) {
      throw const QuickFailure('connection_closed');
    }
    final id = const Uuid().v4();
    final reply = _quickReplies[id] = Completer<Map<String, dynamic>>();
    try {
      try {
        _send('quick_request', {'op': op, ...fields, 'id': id});
      } catch (_) {
        throw const QuickFailure('unconfirmed');
      }
      return quickResponse(
        await reply.future.timeout(
          const Duration(seconds: 15),
          onTimeout: () => throw const QuickFailure('unconfirmed'),
        ),
      );
    } finally {
      _quickReplies.remove(id);
    }
  }

  @override
  Future<ScanDelivery> sendBarcode(String id, String text) async {
    if (_closed || !_connected) return ScanDelivery.disconnected;
    if (!_barcodeAvailable) return ScanDelivery.unsupported;
    if (!canTypeBarcode(text)) return ScanDelivery.invalidText;
    // Repeated callers can observe the same pending delivery without sending twice.
    if (_barcodeReplies[id] case final pending?) return pending.future;
    final reply = _barcodeReplies[id] = Completer<ScanDelivery>();
    final timeout = Timer(const Duration(seconds: 8), () {
      _barcodeReplies.remove(id)?.complete(ScanDelivery.unconfirmed);
    });
    try {
      _send('barcode_scan', {'id': id, 'text': text});
    } catch (_) {
      _barcodeReplies.remove(id)?.complete(ScanDelivery.unconfirmed);
    }
    return reply.future.whenComplete(timeout.cancel);
  }

  @override
  Future<WebSocket> openFiles(String operation, {String? fileId}) async {
    final endpoint = _endpoint;
    final client = _client;
    if (_closed ||
        !_connected ||
        !filesAvailable ||
        endpoint == null ||
        client == null) {
      throw const ProtocolFailure('connection_closed');
    }
    final id = const Uuid().v4();
    final reply = _fileTickets[id] = Completer<String>();
    try {
      _send('files_open', {
        'id': id,
        'operation': operation,
        'fileId': ?fileId,
      });
      final ticket = await reply.future.timeout(const Duration(seconds: 6));
      final opening = WebSocket.connect(
        endpoint.replace(path: '/files').toString(),
        customClient: client,
        compression: CompressionOptions.compressionOff,
      );
      final socket = await opening.timeout(
        const Duration(seconds: 6),
        onTimeout: () {
          unawaited(
            opening.then<void>((socket) async {
              await socket.close();
            }, onError: (_) {}),
          );
          throw TimeoutException('File stream');
        },
      );
      socket.add(
        jsonEncode({'v': 1, 'type': 'files_attach', 'ticket': ticket}),
      );
      return socket;
    } finally {
      _fileTickets.remove(id);
    }
  }

  @override
  GamepadTransport? openGamepad() {
    if (_closed || !_connected || !_gamepadAvailable || _gamepad != null) {
      return null;
    }
    return _gamepad = GamepadChannel(
      id: const Uuid().v4(),
      send: _send,
      onClosed: () => _gamepad = null,
    );
  }

  @override
  RemoteDesktopTransport? openDesktop() => _openDesktop(trackpadOnly: false);

  @override
  RemoteDesktopTransport? openQuickTrackpad() =>
      _openDesktop(trackpadOnly: true);

  RemoteDesktopTransport? _openDesktop({required bool trackpadOnly}) {
    final endpoint = _endpoint;
    final client = _client;
    if (_closed ||
        !_connected ||
        !(trackpadOnly ? _trackpadAvailable : _desktopAvailable) ||
        endpoint == null ||
        client == null ||
        _desktop != null) {
      return null;
    }
    Future<WebSocket> openStream(String path) {
      final opening = WebSocket.connect(
        endpoint.replace(path: path).toString(),
        customClient: client,
        compression: CompressionOptions.compressionOff,
      );
      return opening.timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          unawaited(
            opening.then<void>((socket) async {
              await socket.close();
            }, onError: (_) {}),
          );
          throw TimeoutException('Remote desktop stream');
        },
      );
    }

    return _desktop = DesktopChannel(
      id: const Uuid().v4(),
      send: (type, fields) => _send(type, fields),
      trackpadOnly: trackpadOnly,
      openMedia: () => openStream('/desktop-stream'),
      openAudio: () => openStream('/desktop-audio'),
      onClosed: (desktop) {
        if (identical(_desktop, desktop)) _desktop = null;
      },
    );
  }

  void _ping(bool test) {
    if (_closed ||
        !_connected ||
        _pings.values.any((ping) => (ping.$2 != null) == test)) {
      return;
    }
    final id = ++_nextPing;
    final stopwatch = test ? (Stopwatch()..start()) : null;
    final timeout = Timer(
      const Duration(seconds: 6),
      () => _fail('connection_timeout'),
    );
    _pings[id] = (timeout, stopwatch);
    try {
      _send('ping', {'id': id, if (test) 'test': true});
      if (test) _emitConnected();
    } catch (_) {
      _fail('connection_closed');
    }
  }

  void _emitConnected() => _emit(
    ConnectionUpdate(
      ConnectionPhase.connected,
      roundTrip: _roundTrip,
      testing: _pings.values.any((ping) => ping.$2 != null),
      desktopAvailable: _desktopAvailable,
      gamepadAvailable: _gamepadAvailable,
      gamepadCoopAvailable: _gamepadCoopAvailable,
      trackpadAvailable: _trackpadAvailable,
      filesAvailable: filesAvailable,
      barcodeAvailable: _barcodeAvailable,
      quickAvailable: _quickAvailable,
      clipboardAvailable: _clipboardAvailable,
      presentationAvailable: _presentationAvailable,
    ),
  );

  void _emit(ConnectionUpdate event) {
    if (!_closed) _events.add(event);
  }

  void _fail(String code) {
    if (_closed) return;
    _emit(ConnectionUpdate(ConnectionPhase.disconnected, detail: code));
    unawaited(close());
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _desktop?.connectionEnded('connection_closed');
    _gamepad?.connectionEnded('connection_closed');
    _heartbeat?.cancel();
    for (final reply in _barcodeReplies.values) {
      reply.complete(ScanDelivery.unconfirmed);
    }
    _barcodeReplies.clear();
    for (final reply in _quickReplies.values) {
      reply.complete({'code': 'unconfirmed'});
    }
    _quickReplies.clear();
    for (final reply in _clipboardReplies.values) {
      reply.complete('unconfirmed');
    }
    _clipboardReplies.clear();
    unawaited(_clipboardOffers.close());
    for (final ticket in _fileTickets.values) {
      ticket.completeError(const ProtocolFailure('connection_closed'));
    }
    _fileTickets.clear();
    for (final ping in _pings.values) {
      ping.$1.cancel();
    }
    _pings.clear();
    _client?.close(force: true);
    final socket = _socket;
    final reader = _reader;
    unawaited(_events.close());
    if (socket != null) {
      try {
        await socket.close().timeout(const Duration(seconds: 2));
      } catch (_) {
        // Stream cancellation below releases the connection on a lost network.
      }
    }
    await reader?.cancel();
  }
}
