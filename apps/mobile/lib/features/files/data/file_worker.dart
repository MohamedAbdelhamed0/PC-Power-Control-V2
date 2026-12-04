import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../domain/transfer.dart';
import 'file_store.dart';

const fileChunk = 128 * 1024;
const _sendWindow = 8;

class FileFailure implements Exception {
  const FileFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

class FileWire {
  FileWire(this._socket) : _reader = StreamIterator(_socket);
  final WebSocket _socket;
  final StreamIterator<dynamic> _reader;

  void send(String type, [Map<String, Object?> fields = const {}]) =>
      _socket.add(jsonEncode({'v': 1, 'type': type, ...fields}));

  Future<Object> read({Duration deadline = const Duration(seconds: 90)}) async {
    if (!await _reader.moveNext().timeout(deadline)) {
      throw const FileFailure('connection_closed');
    }
    final value = _reader.current;
    if (value is List<int>) return value;
    final message = (jsonDecode(value as String) as Map)
        .cast<String, Object?>();
    if (message['v'] != 1) throw const FileFailure('Invalid file protocol');
    if (message['type'] == 'files_error') {
      throw FileFailure('${message['message']}');
    }
    return message;
  }

  Future<Map<String, Object?>> message(String type) async {
    final value = await read();
    if (value is! Map<String, Object?> || value['type'] != type) {
      throw const FileFailure('Unexpected file response');
    }
    return value;
  }

  Future<void> close() async {
    unawaited(
      _socket
          .close()
          .timeout(const Duration(seconds: 2))
          .catchError((Object _) {}),
    );
    await _reader.cancel();
  }

  Future<void> stop() async {
    await _socket.close().timeout(const Duration(seconds: 2), onTimeout: () {});
  }
}

class FileWorker {
  const FileWorker(this.store);
  final FileStore store;

  Future<void> upload(
    Transfer file,
    FileWire wire,
    void Function(int) progress,
  ) async {
    wire.send('files_put', {
      'id': file.id,
      'name': file.name,
      'size': file.size,
    });
    final response = await wire.read(deadline: const Duration(minutes: 30));
    if (response is Map && response['type'] == 'files_complete') return;
    final offset = response is Map && response['type'] == 'files_ready'
        ? response['offset']
        : null;
    if (offset is! int || offset < 0 || offset > file.size) {
      throw const FileFailure('Invalid resume offset');
    }
    final source = store.source(file.id);
    if (await source.length() != file.size) {
      throw const FileFailure('source_changed');
    }
    final digest = _Digest();
    await for (final bytes in source.openRead(0, offset)) {
      digest.append(bytes);
    }
    final reader = await source.open();
    try {
      var sent = offset;
      await reader.setPosition(offset);
      progress(sent);
      while (sent < file.size) {
        final offsets = <int>[];
        for (var chunk = 0; chunk < _sendWindow && sent < file.size; chunk++) {
          final bytes = await reader.read(min(fileChunk, file.size - sent));
          if (bytes.isEmpty) throw const FileFailure('source_changed');
          digest.append(bytes);
          wire._socket.add(bytes);
          sent += bytes.length;
          offsets.add(sent);
        }
        for (final expected in offsets) {
          if ((await wire.message('files_ack'))['offset'] != expected) {
            throw const FileFailure('Invalid acknowledgement');
          }
          progress(expected);
        }
      }
    } finally {
      await reader.close();
    }
    wire.send('files_finish', {'sha256': digest.finish()});
    await wire.message('files_complete');
  }

  Future<Transfer> download(
    Transfer file,
    FileWire wire,
    void Function(int) progress,
    Future<void> Function(Transfer) published,
  ) async {
    final part = store.partial(file.id);
    final complete = file.status == 'complete';
    var offset = complete
        ? file.size
        : await part.exists()
        ? await part.length()
        : 0;
    if (offset > file.size) throw const FileFailure('Invalid partial file');
    wire.send('files_get', {'id': file.id, 'offset': offset});
    final response = await wire.read(deadline: const Duration(minutes: 30));
    if (response is Map && response['type'] == 'files_complete' && complete) {
      return file;
    }
    if (response is! Map ||
        response['type'] != 'files_ready' ||
        response['offset'] != offset) {
      throw const FileFailure('Invalid resume offset');
    }
    final digest = _Digest();
    if (!complete) {
      if (offset > 0) {
        await for (final bytes in part.openRead(0, offset)) {
          digest.append(bytes);
        }
      }
      final output = await part.open(mode: FileMode.append);
      try {
        while (offset < file.size) {
          final bytes = await wire.read();
          if (bytes is! List<int> ||
              bytes.isEmpty ||
              bytes.length > fileChunk ||
              offset + bytes.length > file.size) {
            throw const FileFailure('Invalid file chunk');
          }
          await output.writeFrom(bytes);
          await output.flush();
          digest.append(bytes);
          offset += bytes.length;
          wire.send('files_ack', {'offset': offset});
          progress(offset);
        }
      } finally {
        await output.close();
      }
    }
    final finish = await wire.message('files_finish');
    var result = file;
    if (!complete) {
      if (finish['sha256'] != digest.finish()) {
        await part.delete();
        throw const FileFailure('checksum_mismatch');
      }
      final name = await store.publish(file);
      result = file.change(name: name, status: 'complete', offset: offset);
      await published(result);
      await store.cleanup(file.id);
    }
    wire.send('files_commit');
    await wire.message('files_complete');
    return result;
  }
}

class _Digest implements Sink<Digest> {
  _Digest() {
    _input = sha256.startChunkedConversion(this);
  }
  late final ByteConversionSink _input;
  late Digest _result;

  @override
  void add(Digest data) => _result = data;
  @override
  void close() {}
  void append(List<int> bytes) => _input.add(bytes);
  String finish() {
    _input.close();
    return _result.toString();
  }
}
