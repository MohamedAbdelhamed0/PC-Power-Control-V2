import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;

import '../../connection/data/protocol.dart';
import '../domain/desktop.dart';
import 'desktop_audio.dart';

class DesktopChannel implements RemoteDesktopTransport, DesktopAudioTransport {
  DesktopChannel({
    required this.id,
    required this.send,
    required this.openMedia,
    required this.openAudio,
    required this.onClosed,
    this.trackpadOnly = false,
  });

  final String id;
  final bool trackpadOnly;
  final void Function(String, Map<String, Object?>) send;
  final Future<WebSocket> Function() openMedia;
  final Future<WebSocket> Function() openAudio;
  final void Function(DesktopChannel) onClosed;

  late final _audio = DesktopAudio(id: id, send: _send, open: openAudio);

  @override
  ValueListenable<DesktopAudioState> get audioState => _audio.state;

  @override
  void toggleAudio() => _audio.toggle();

  static const _maxJpeg = 1024 * 1024;
  final _events = StreamController<DesktopEvent>();
  WebSocket? _media;
  StreamSubscription<dynamic>? _subscription;
  Timer? _opening;
  bool _closed = false;
  bool _started = false;
  bool _inputAttached = false;

  @override
  Stream<DesktopEvent> get updates => _events.stream;

  @override
  void start() {
    if (_started || _closed) return;
    _started = true;
    _opening = Timer(
      const Duration(seconds: 12),
      () => _finish('stream_timeout'),
    );
    _send('desktop_start', {if (trackpadOnly) 'mode': 'trackpad'});
  }

  void receive(Map<String, dynamic> message) {
    if (_closed || message['controlId'] != id) return;
    switch (message['type']) {
      case 'desktop_started':
        if (trackpadOnly) {
          if (message['mode'] != 'trackpad') {
            _finish('invalid_message');
            return;
          }
          _inputAttached = true;
          _opening?.cancel();
          return;
        }
        if (message['audio'] == true) _audio.available();
        final ticket = message['ticket'];
        if (ticket is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(ticket)) {
          _finish('invalid_message');
        } else {
          unawaited(_attach(ticket));
        }
      case 'desktop_audio_ticket':
        _audio.receive(message);
      case 'desktop_state':
        final displayList = message['displays'];
        final generation = message['generation'];
        if (displayList is! List || generation is! int) {
          _finish('invalid_message');
          return;
        }
        final displays = [
          for (final raw in displayList)
            if (raw case {
              'id': final String id,
              'label': final String label,
              'width': final int width,
              'height': final int height,
              'primary': final bool primary,
            } when width > 0 && height > 0)
              DesktopDisplay(
                id: id,
                label: label,
                width: width,
                height: height,
                primary: primary,
              ),
        ];
        _events.add(
          DesktopSelection(
            displays,
            message['selected'] as String?,
            generation,
            message['issue'] as String?,
            extraTools: message['tools'] == true,
            trackpadOnly:
                trackpadOnly &&
                _inputAttached &&
                message['trackpadOnly'] == true,
            quality: StreamQuality.values
                .where((value) => value.name == message['quality'])
                .firstOrNull,
          ),
        );
      case 'desktop_focus':
        if (message case {
          'generation': final int generation,
          'clickId': final int clickId,
          'editable': final bool editable,
        }) {
          _events.add(DesktopFocus(generation, clickId, editable));
        }
      case 'desktop_notice':
        final code = message['code'] as String? ?? 'invalid_message';
        if (_media == null && !_inputAttached) {
          _finish(code);
        } else {
          _events.add(DesktopNotice(code));
        }
      case 'desktop_ended':
        connectionEnded(message['code'] as String? ?? 'ended');
    }
  }

  Future<void> _attach(String ticket) async {
    try {
      final media = await openMedia();
      if (_closed) {
        unawaited(media.close());
        return;
      }
      _media = media;
      _opening?.cancel();
      media.add(
        jsonEncode(encodeMessage('desktop_attach', {'ticket': ticket})),
      );
      _subscription = media.listen(
        _frame,
        onError: (Object _) => _finish('stream_closed'),
        onDone: () {
          // The control socket can still deliver the reason Windows stopped.
          if (!_closed) {
            _opening = Timer(
              const Duration(milliseconds: 400),
              () => _finish('stream_closed'),
            );
          }
        },
      );
    } catch (_) {
      _finish('stream_closed');
    }
  }

  void _frame(dynamic message) {
    if (_closed) return;
    if (message is! List<int> ||
        message.length < 11 ||
        message.length > _maxJpeg + 8) {
      _finish('invalid_message');
      return;
    }
    final bytes = message is Uint8List ? message : Uint8List.fromList(message);
    if (bytes[8] != 0xff || bytes[9] != 0xd8) {
      _finish('invalid_message');
      return;
    }
    final header = ByteData.sublistView(bytes, 0, 8);
    _events.add(
      DesktopFrame(
        header.getUint32(0),
        header.getUint32(4),
        Uint8List.sublistView(bytes, 8),
      ),
    );
  }

  void _send(String type, [Map<String, Object?> fields = const {}]) {
    if (_closed) return;
    try {
      send(type, {'controlId': id, ...fields});
    } catch (_) {
      connectionEnded('connection_closed');
    }
  }

  void _input(
    int generation,
    String action, [
    Map<String, Object?> fields = const {},
  ]) => _send('desktop_input', {
    'generation': generation,
    'action': action,
    ...fields,
  });

  Map<String, Object?> _position(DesktopPoint? position) => {
    if (position != null) 'x': position.x,
    if (position != null) 'y': position.y,
  };

  @override
  void select(String id) => _send('desktop_select', {'displayId': id});

  @override
  void setQuality(StreamQuality quality) =>
      _send('desktop_quality', {'quality': quality.name});

  @override
  void move(int generation, DesktopPoint position) =>
      _input(generation, 'move', _position(position));

  @override
  void relative(int generation, double dx, double dy) =>
      _input(generation, 'relative', {'dx': dx, 'dy': dy});

  @override
  void click(
    int generation,
    MouseButton button, {
    DesktopPoint? position,
    int? clickId,
  }) => _input(generation, 'click', {
    'button': button == MouseButton.doubleLeft ? 'double_left' : button.name,
    'clickId': ?clickId,
    ..._position(position),
  });

  @override
  void press(int generation, DesktopPoint? position) =>
      _input(generation, 'down', _position(position));

  @override
  void release(int generation) => _input(generation, 'release');

  @override
  void scroll(int generation, int steps) =>
      _input(generation, 'scroll', {'steps': steps});

  @override
  void write(int generation, String text) =>
      _input(generation, 'text', {'text': text});

  @override
  void key(int generation, RemoteKey key) =>
      _input(generation, 'key', {'key': key.name});

  @override
  void acknowledge(int sequence) {
    if (_closed) return;
    try {
      _media?.add(
        jsonEncode(encodeMessage('desktop_ack', {'sequence': sequence})),
      );
    } catch (_) {
      _finish('stream_closed');
    }
  }

  @override
  void close() => _finish('ended');

  void _finish(String code) {
    if (_closed) return;
    if (_started) {
      try {
        send('desktop_end', {'controlId': id});
      } catch (_) {
        /* Socket is closing. */
      }
    }
    connectionEnded(code);
  }

  void connectionEnded(String code) {
    if (_closed) return;
    _closed = true;
    _audio.close();
    _opening?.cancel();
    final media = _media;
    final subscription = _subscription;
    if (subscription != null) unawaited(subscription.cancel());
    if (media != null) {
      unawaited(media.close().then<void>((_) {}, onError: (_) {}));
    }
    _events.add(DesktopEnded(code));
    unawaited(_events.close());
    onClosed(this);
  }
}
