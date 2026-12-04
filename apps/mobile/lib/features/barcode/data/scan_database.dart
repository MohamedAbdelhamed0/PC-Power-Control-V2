import 'package:sqflite/sqflite.dart';

import '../domain/scan.dart';

class ScanDatabase implements ScanHistory {
  Future<Database>? _opening;

  Future<Database> _db() async {
    final opening = _opening ??= _open();
    try {
      return await opening;
    } catch (_) {
      if (identical(_opening, opening)) _opening = null;
      rethrow;
    }
  }

  Future<Database> _open() async {
    final directory = await getDatabasesPath();
    return openDatabase(
      '$directory/pc_power_scans.db',
      version: 1,
      onCreate: (db, _) => db.execute('''
          CREATE TABLE scans (
            id TEXT PRIMARY KEY NOT NULL,
            text TEXT NOT NULL,
            format TEXT NOT NULL,
            scanned_at INTEGER NOT NULL,
            pc_name TEXT,
            delivery TEXT NOT NULL
          )
        '''),
      onOpen: (db) async {
        await db.update(
          'scans',
          {'delivery': ScanDelivery.unconfirmed.name},
          where: 'delivery = ?',
          whereArgs: [ScanDelivery.sending.name],
        );
      },
    );
  }

  @override
  Future<List<ScanEntry>> list() async {
    final rows = await (await _db()).query(
      'scans',
      orderBy: 'scanned_at DESC, rowid DESC',
    );
    return [
      for (final row in rows)
        ScanEntry(
          id: row['id'] as String,
          text: row['text'] as String,
          format: row['format'] as String,
          scannedAt: DateTime.fromMillisecondsSinceEpoch(
            row['scanned_at'] as int,
          ),
          pcName: row['pc_name'] as String?,
          delivery: ScanDelivery.values.byName(row['delivery'] as String),
        ),
    ];
  }

  @override
  Future<void> add(ScanEntry scan) async {
    await (await _db()).insert('scans', {
      'id': scan.id,
      'text': scan.text,
      'format': scan.format,
      'scanned_at': scan.scannedAt.millisecondsSinceEpoch,
      'pc_name': scan.pcName,
      'delivery': scan.delivery.name,
    });
  }

  @override
  Future<void> updateDelivery(String id, ScanDelivery result) async {
    await (await _db()).update(
      'scans',
      {'delivery': result.name},
      where: 'id = ?',
      whereArgs: [id],
    );
  }
}
