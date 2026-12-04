import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../connection/data/protocol.dart';
import '../domain/desktop.dart';

class DesktopAudio {
  DesktopAudio({required this.id, required this.send, required this.open});

  final String id;
  final void Function(String, Map<String, Object?>) send;
  final Future<WebSocket> Function() open;
  final state = ValueNotifier(DesktopAudioState.unavailable);

  static const _player = MethodChannel('pc_power/remote_audio');
  static final _ticketPattern = RegExp(r'^[a-f0-9]{64}$');
  WebSocket? _socket;
  Timer? _opening;
  String? _playerId;
  var _attempt = 0;
  var _accepted = false;

  void available() {
    if (state.value == DesktopAudioState.unavailable) {
      state.value = DesktopAudioState.off;
    }
  }

  void toggle() {
    switch (state.value) {
      case DesktopAudioState.unavailable:
        return;
      case DesktopAudioState.connecting:
      case DesktopAudioState.playing:
        _reset(DesktopAudioState.off);
      case DesktopAudioState.off:
      case DesktopAudioState.failed:
        final request = ++_attempt;
        _accepted = false;
        state.value = DesktopAudioState.connecting;
        _opening = Timer(const Duration(seconds: 12), () {
          if (request == _attempt) _reset(DesktopAudioState.failed);
        });
        send('desktop_audio_start', {'request': request});
    }
  }

  void receive(Map<String, dynamic> reply) {
    if (reply['request'] != _attempt ||
        _accepted ||
        state.value != DesktopAudioState.connecting) {
      return;
    }
    _accepted = true;
    final ticket = reply['ticket'];
    if (ticket is! String || !_ticketPattern.hasMatch(ticket)) {
      _reset(DesktopAudioState.failed);
      return;
    }
    unawaited(_play(ticket, _attempt));
  }

  Future<void> _play(String ticket, int attempt) async {
    try {
      final socket = await open();
      if (attempt != _attempt) {
        unawaited(_close(socket));
        return;
      }
      _socket = socket;
      socket.pingInterval = const Duration(seconds: 10);
      socket.add(
        jsonEncode(encodeMessage('desktop_audio_attach', {'ticket': ticket})),
      );
      final player = '$id-$attempt';
      var playing = false;
      await for (final frame in socket) {
        if (attempt != _attempt) break;
        if (!playing) {
          final header = decodeMessage(frame);
          final rate = header['rate'];
          if (header['type'] != 'desktop_audio_format' ||
              header['encoding'] != 'pcm16le' ||
              header['channels'] != 2 ||
              rate is! int ||
              rate < 8000 ||
              rate > 192000) {
            throw const ProtocolFailure('invalid_audio_format');
          }
          _playerId = player;
          await _player.invokeMethod<void>('start', {
            'id': player,
            'rate': rate,
          });
          if (attempt != _attempt) break;
          _opening?.cancel();
          playing = true;
          state.value = DesktopAudioState.playing;
          continue;
        }
        if (frame is! List<int> ||
            frame.length <= 4 ||
            frame.length > 15364 ||
            frame.length % 4 != 0) {
          throw const ProtocolFailure('invalid_audio_packet');
        }
        final bytes = frame is Uint8List ? frame : Uint8List.fromList(frame);
        final sequence = ByteData.sublistView(bytes, 0, 4).getUint32(0);
        await _player.invokeMethod<void>('write', {
          'id': player,
          'pcm': Uint8List.sublistView(bytes, 4),
        });
        if (attempt != _attempt) break;
        socket.add(
          jsonEncode(
            encodeMessage('desktop_audio_ack', {'sequence': sequence}),
          ),
        );
      }
    } catch (_) {
      // An audio failure leaves the remote desktop and paired connection open.
    } finally {
      if (attempt == _attempt) _reset(DesktopAudioState.failed);
    }
  }

  void close() => _reset(DesktopAudioState.unavailable);

  void _reset(DesktopAudioState next) {
    _attempt++;
    _opening?.cancel();
    final socket = _socket;
    _socket = null;
    if (socket != null) unawaited(_close(socket));
    final player = _playerId;
    _playerId = null;
    if (player != null) {
      unawaited(
        _player
            .invokeMethod<void>('stop', {'id': player})
            .then<void>((_) {}, onError: (_) {}),
      );
    }
    state.value = next;
  }

  Future<void> _close(WebSocket socket) async {
    try {
      await socket.close();
    } catch (_) {
      // The transport may already be closed by the host.
    }
  }
}
