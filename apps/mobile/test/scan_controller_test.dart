import 'package:flutter_test/flutter_test.dart';
import 'package:pc_power_mobile/features/barcode/controller/scan_controller.dart';
import 'package:pc_power_mobile/features/barcode/domain/scan.dart';
import 'package:pc_power_mobile/features/discovery/domain/discovery.dart';

const _pc = NearbyPc(
  id: 'paired-pc',
  name: 'Office PC',
  version: 1,
  addresses: ['127.0.0.1'],
  port: 48731,
);

void main() {
  test(
    'saves each scan before sending and records ambiguous delivery once',
    () async {
      final history = _History();
      final sent = <String>[];
      final controller = ScanController(
        history: history,
        send: (pcId, id, text) async {
          expect(pcId, _pc.id);
          expect(history.entries[id]!.delivery, ScanDelivery.sending);
          expect(history.entries[id]!.text, text);
          sent.add(id);
          throw StateError('Connection lost after send');
        },
        historyChanged: () {},
      );
      const text = '  00123 / café 🐈  ';
      for (var i = 0; i < 2; i++) {
        final result = await controller.record(
          text: text,
          format: 'QR code',
          pc: _pc,
        );
        expect(result.entry.delivery, ScanDelivery.unconfirmed);
        expect(result.deliverySaved, isTrue);
      }
      expect(sent.toSet(), hasLength(2));
      expect(
        await history.list(),
        everyElement(
          isA<ScanEntry>()
              .having((scan) => scan.text, 'text', text)
              .having(
                (scan) => scan.delivery,
                'delivery',
                ScanDelivery.unconfirmed,
              ),
        ),
      );
    },
  );

  test(
    'keeps local and unsupported text in history and skips network delivery',
    () async {
      final history = _History();
      final controller = ScanController(
        history: history,
        send: (_, _, _) async => fail('Unexpected delivery'),
        historyChanged: () {},
      );
      final local = await controller.record(
        text: '00123',
        format: 'EAN-13',
        pc: null,
      );
      final invalid = await controller.record(
        text: 'A\tB',
        format: 'QR code',
        pc: _pc,
      );
      expect(local.entry.delivery, ScanDelivery.local);
      expect(invalid.entry.delivery, ScanDelivery.invalidText);
      expect((await history.list()).map((scan) => scan.text), [
        '00123',
        'A\tB',
      ]);
    },
  );

  test(
    'failed local save prevents sending; failed acknowledgement save preserves the scan',
    () async {
      final history = _History()..failInsert = true;
      var sends = 0;
      final controller = ScanController(
        history: history,
        send: (_, _, _) async {
          sends++;
          return ScanDelivery.typed;
        },
        historyChanged: () {},
      );
      Future<({ScanEntry entry, bool deliverySaved})> record() =>
          controller.record(text: '00123', format: 'QR code', pc: _pc);
      await expectLater(record(), throwsStateError);
      expect(sends, 0);
      history
        ..failInsert = false
        ..failUpdate = true;
      final result = await record();
      expect(result.entry.delivery, ScanDelivery.typed);
      expect(result.deliverySaved, isFalse);
      expect(sends, 1);
      expect((await history.list()).single.text, '00123');
    },
  );
}

class _History implements ScanHistory {
  final entries = <String, ScanEntry>{};
  bool failInsert = false;
  bool failUpdate = false;

  @override
  Future<List<ScanEntry>> list() async => entries.values.toList();

  @override
  Future<void> add(ScanEntry scan) async {
    if (failInsert) throw StateError('Insert failed');
    entries[scan.id] = scan;
  }

  @override
  Future<void> updateDelivery(String id, ScanDelivery result) async {
    if (failUpdate) throw StateError('Update failed');
    entries[id] = entries[id]!.withDelivery(result);
  }
}
