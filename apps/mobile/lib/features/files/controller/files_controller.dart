import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../connection/data/background_connection.dart';
import '../data/file_store.dart';
import '../data/file_worker.dart';
import '../domain/transfer.dart';

final filesProvider = NotifierProvider<FilesController, FilesView>(
  FilesController.new,
);

class FilesView {
  const FilesView({
    this.items = const [],
    this.receiving = true,
    this.destination = '',
    this.error,
  });
  final List<Transfer> items;
  final bool receiving;
  final String destination;
  final String? error;
}

class FilesController extends Notifier<FilesView> {
  final _store = FileStore();
  final _items = <String, Transfer>{};
  late Future<void> _loaded;
  FilesConnection? _link;
  String? _host;
  String? _hostName;
  Timer? _timer;
  bool _running = false;
  bool _preferReceive = true;
  String? _active;
  FileWire? _wire;
  String? _error;
  DateTime _lastProgress = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastNotice = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  FilesView build() {
    ref.onDispose(() {
      _timer?.cancel();
      final wire = _wire;
      if (wire != null) unawaited(wire.stop());
    });
    _loaded = Future<void>.microtask(() async {
      try {
        for (final item in await _store.load()) {
          _items[item.id] = item;
        }
        _publish();
      } catch (error) {
        _error = '$error';
        _publish();
        rethrow;
      }
    });
    unawaited(_loaded.catchError((Object _) {}));
    return const FilesView();
  }

  void attach(String host, String name, FilesConnection link) {
    _host = host;
    _hostName = name;
    _link = link;
    _timer?.cancel();
    _timer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_poll()),
    );
    unawaited(_poll());
  }

  void detach() {
    _link = null;
    _timer?.cancel();
    _timer = null;
    final wire = _wire;
    if (wire != null) unawaited(wire.stop().catchError((Object _) {}));
  }

  Future<void> forget(String host) async {
    await _safe(() async {
      for (final item
          in _items.values
              .where((item) => item.host == host && item.status != 'complete')
              .toList()) {
        await _set(item.change(status: 'cancelled'));
        if (_active != item.id) await _store.cleanup(item.id);
      }
    });
  }

  Future<List<({String uri, String name})>> pick() => _store.pick();

  Future<void> send(String host, List<({String uri, String name})> items) =>
      _safe(() async {
        for (final item in items) {
          final transfer = Transfer(
            id: const Uuid().v4(),
            host: host,
            name: _safeName(item.name),
            outgoing: true,
            size: 0,
            uri: item.uri,
            updated: DateTime.now().millisecondsSinceEpoch,
          );
          await _set(transfer);
        }
        unawaited(_poll());
      });

  Future<void> queueSharedFile(
    String host,
    String id,
    String uri,
    String name,
  ) async {
    await _loaded;
    if (_items[id] case final existing?) {
      if (existing.host != host) {
        throw const FileFailure('Conflicting share destination');
      }
      return;
    }
    final source = Transfer(
      id: id,
      host: host,
      name: _safeName(name),
      outgoing: true,
      size: 0,
      uri: uri,
      updated: DateTime.now().millisecondsSinceEpoch,
    );
    try {
      final size = await _store.stage(source);
      final saved = Transfer(
        id: id,
        host: host,
        name: source.name,
        outgoing: true,
        size: size,
        updated: DateTime.now().millisecondsSinceEpoch,
      );
      await _store.save(saved);
      _items[id] = saved;
      _publish();
      unawaited(_poll());
    } catch (_) {
      await _store.cleanup(id);
      rethrow;
    }
  }

  Future<void> setReceiving(bool value) =>
      _safe(() => _store.setReceiving(value));
  Future<void> chooseDestination() => _safe(_store.chooseDestination);
  Future<void> resetDestination() => _safe(_store.resetDestination);

  void cancelActive() {
    final active = _active;
    if (active != null) unawaited(cancel(active));
  }

  Future<void> cancel(String id) => _safe(() async {
    final item = _items[id];
    if (item == null || item.status == 'complete') return;
    await _set(item.change(status: 'cancelling'));
    if (_active == id) {
      await _wire?.stop();
    } else {
      await _store.cleanup(id);
    }
    unawaited(_poll());
  });

  void _publish() {
    if (!ref.mounted) return;
    final sorted = _items.values.toList()
      ..sort((a, b) => b.updated.compareTo(a.updated));
    state = FilesView(
      items: sorted,
      receiving: _store.receiving,
      destination: _store.destination,
      error: _error,
    );
  }

  Future<void> _set(Transfer item) async {
    _items[item.id] = item;
    await _store.save(item);
    _publish();
  }

  Future<void> _safe(Future<void> Function() action) async {
    try {
      await _loaded;
      _error = null;
      await action();
    } catch (error) {
      _error = '$error';
    }
    _publish();
  }

  Future<void> _poll() async {
    final link = _link;
    final host = _host;
    if (_running || link == null || host == null || !link.filesAvailable) {
      return;
    }
    _running = true;
    try {
      await _loaded;
      if (!identical(_link, link)) return;
      final items = _items.values.where((item) => item.host == host).toList()
        ..sort((a, b) => a.updated.compareTo(b.updated));
      final cancelled = items
          .where((item) => item.status == 'cancelling')
          .firstOrNull;
      if (cancelled != null) {
        await _withWire(link, 'files_cancel', cancelled.id, (wire) async {
          wire.send('files_cancel', {'id': cancelled.id});
          await wire.message('files_cancelled');
        });
        await _store.cleanup(cancelled.id);
        await _set(cancelled.change(status: 'cancelled'));
        return;
      }
      final next = items
          .where((item) => item.outgoing && item.status == 'queued')
          .firstOrNull;
      if ((_preferReceive || next == null) &&
          _store.receiving &&
          _store.canReceive) {
        _preferReceive = false;
        final offer = await _withWire(link, 'files_list', null, (wire) async {
          wire.send('files_list');
          return (await wire.message('files_list'))['next'] as Map?;
        });
        if (offer != null) {
          final id = offer['id'] as String;
          final size = offer['size'] as int;
          if (!FileStore.idPattern.hasMatch(id) || size < 0) {
            throw const FileFailure('Invalid file offer');
          }
          final item =
              _items[id] ??
              Transfer(
                id: id,
                host: host,
                name: _safeName(offer['name'] as String),
                outgoing: false,
                size: size,
                updated: DateTime.now().millisecondsSinceEpoch,
              );
          if (item.host != host || item.size != size || item.outgoing) {
            throw const FileFailure('Conflicting file offer');
          }
          if (item.status != 'failed') {
            await _transfer(link, item);
            return;
          }
        }
      }
      if (next != null) {
        _preferReceive = true;
        await _transfer(link, next);
      }
    } catch (error) {
      if (identical(_link, link)) {
        _error = '$error';
        _publish();
      }
    } finally {
      _running = false;
    }
  }

  Future<T> _withWire<T>(
    FilesConnection link,
    String operation,
    String? id,
    Future<T> Function(FileWire) action,
  ) async {
    final wire = FileWire(await link.openFiles(operation, fileId: id));
    if (!identical(_link, link)) {
      await wire.close();
      throw const FileFailure('connection_closed');
    }
    _wire = wire;
    try {
      return await action(wire);
    } finally {
      if (identical(_wire, wire)) _wire = null;
      await wire.close();
    }
  }

  Future<void> _transfer(FilesConnection link, Transfer original) async {
    _active = original.id;
    var item = original;
    var preparing = false;
    final worker = FileWorker(_store);
    try {
      if (item.outgoing) {
        final source = _store.source(item.id);
        preparing = true;
        if (!await source.exists()) {
          await _set(item.change(status: 'preparing'));
          item = item.change(size: await _store.stage(item));
        } else {
          item = item.change(size: await source.length());
        }
        preparing = false;
      }
      if (_cancelled(item.id)) return;
      if (item.status != 'complete') {
        item = item.change(status: 'transferring');
        await _set(item);
      }
      void progress(int bytes) {
        if (_cancelled(item.id)) throw const FileFailure('cancelled');
        final now = DateTime.now();
        if (now.difference(_lastProgress).inMilliseconds < 180 &&
            bytes != item.size) {
          return;
        }
        _lastProgress = now;
        item = item.change(offset: bytes);
        _items[item.id] = item;
        _publish();
        if (now.difference(_lastNotice).inMilliseconds >= 1000 &&
            _hostName != null) {
          _lastNotice = now;
          _notice(
            item.name,
            progress: item.size == 0 ? 0 : (bytes * 100 ~/ item.size),
          );
        }
      }

      await _withWire(
        link,
        item.outgoing ? 'files_put' : 'files_get',
        item.id,
        (wire) async {
          if (item.outgoing) {
            await worker.upload(item, wire, progress);
            await _set(item.change(status: 'complete', offset: item.size));
          } else {
            await worker.download(item, wire, progress, (completed) async {
              item = completed;
              await _set(completed);
            });
          }
        },
      );
      _error = null;
      await _store.cleanup(item.id);
    } catch (error) {
      if (!_cancelled(item.id) && _items[item.id]?.status != 'complete') {
        final message = '$error';
        final permanent =
            preparing || message == 'source_changed' || message == 'cancelled';
        await _set(
          item.change(status: permanent ? 'failed' : 'queued', error: message),
        );
      }
    } finally {
      if (_cancelled(item.id)) await _store.cleanup(item.id);
      _active = null;
      if (_link != null && _hostName != null) {
        _notice('Connected to $_hostName');
      }
    }
  }

  bool _cancelled(String id) =>
      const {'cancelling', 'cancelled'}.contains(_items[id]?.status);

  void _notice(String text, {int? progress}) => unawaited(
    BackgroundConnection.show(
      text,
      progress: progress,
    ).catchError((Object _) {}),
  );
}

String _safeName(String name) {
  final text = name.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_').trim();
  if (text.isEmpty || text == '.' || text == '..') return 'File';
  return String.fromCharCodes(text.runes.take(80));
}
