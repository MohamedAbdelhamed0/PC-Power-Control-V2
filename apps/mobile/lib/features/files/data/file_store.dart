import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../domain/transfer.dart';

class FileStore {
  static const _documents = MethodChannel('pc_power/documents');
  late final Directory root;
  String destination = '';
  bool canReceive = false;
  bool receiving = true;
  static final idPattern = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
  );

  Future<List<Transfer>> load() async {
    final config = await _configuration();
    root = Directory(config['root'] as String);
    final settings = File('${root.path}/receiving');
    if (await settings.exists()) {
      receiving = (await settings.readAsString()) != 'off';
    }
    final result = <Transfer>[];
    final expiry = DateTime.now()
        .subtract(const Duration(days: 7))
        .millisecondsSinceEpoch;
    await for (final entry in root.list()) {
      if (entry is! File || !entry.path.endsWith('.json')) continue;
      try {
        final item = Transfer.fromJson(
          (jsonDecode(await entry.readAsString()) as Map)
              .cast<String, Object?>(),
        );
        if (!idPattern.hasMatch(item.id)) continue;
        if (item.updated < expiry) {
          await cleanup(item.id);
          await entry.delete();
        } else {
          result.add(
            item.status == 'transferring' || item.status == 'preparing'
                ? item.change(status: 'queued')
                : item,
          );
        }
      } catch (_) {
        /* A damaged record cannot affect other files. */
      }
    }
    return result;
  }

  Future<Map<String, Object?>> _configuration() async {
    final info = (await _documents.invokeMapMethod<String, Object?>('paths'))!;
    destination = info['destination'] as String;
    canReceive = info['canReceive'] == true;
    return info;
  }

  Future<void> setReceiving(bool value) async {
    await File(
      '${root.path}/receiving',
    ).writeAsString(value ? 'on' : 'off', flush: true);
    receiving = value;
  }

  Future<void> chooseDestination() async {
    await _documents.invokeMethod<String>('destination');
    await _configuration();
  }

  Future<void> resetDestination() async {
    await _documents.invokeMethod<void>('resetDestination');
    await _configuration();
  }

  Future<List<({String uri, String name})>> pick() async {
    final records = await _documents.invokeListMethod<Object?>('pick');
    return [
      for (final record in records ?? [])
        (uri: (record as Map)['uri'] as String, name: record['name'] as String),
    ];
  }

  File source(String id) => _file(id, 'source');
  File partial(String id) => _file(id, 'part');
  File _file(String id, String suffix) {
    if (!idPattern.hasMatch(id)) throw const FormatException('Invalid file ID');
    return File('${root.path}/$id.$suffix');
  }

  Future<int> stage(Transfer item) async => (await _documents.invokeMethod<int>(
    'stage',
    {'id': item.id, 'uri': item.uri},
  ))!;
  Future<String> publish(Transfer item) async => (await _documents
      .invokeMethod<String>('publish', {'id': item.id, 'name': item.name}))!;

  Future<void> save(Transfer item) async {
    final tmp = await _file(
      item.id,
      'tmp',
    ).writeAsString(jsonEncode(item.toJson()), flush: true);
    await tmp.rename(_file(item.id, 'json').path);
  }

  Future<void> cleanup(String id) async {
    for (final file in [partial(id), source(id)]) {
      if (await file.exists()) await file.delete();
    }
  }
}
