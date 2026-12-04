import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pc_power_mobile/features/barcode/domain/scan.dart';
import 'package:pc_power_mobile/features/clipboard/domain/clipboard_transfer.dart';
import 'package:pc_power_mobile/features/connection/data/protocol.dart';
import 'package:pc_power_mobile/features/gamepad/domain/gamepad.dart';
import 'package:pc_power_mobile/features/presentation_remote/controller/presentation_controller.dart';
import 'package:pc_power_mobile/features/quick/domain/quick.dart';

void main() {
  final fixture =
      jsonDecode(
            File('../../docs/fixtures/protocol-v1.json').readAsStringSync(),
          )
          as Map<String, dynamic>;

  test('shared gamepad report matches Rust and releases to neutral', () {
    final packet = fixture['gamepadState'] as Map<String, dynamic>;
    final report = const GamepadReport()
        .button(GamepadButton.a, true)
        .button(GamepadButton.dUp, true)
        .button(GamepadButton.rt, true)
        .stick(right: false, x: -1, y: 1);
    expect(
      encodeMessage('gamepad_state', {
        'id': packet['id'],
        'state': report.toMap(),
      }),
      packet,
    );
    expect(report.button(GamepadButton.a, false).toMap()['buttons'], 1);
    expect(report.button(GamepadButton.rt, false).toMap()['rt'], 0);
  });

  test('shared pairing transcript matches Rust', () {
    final transcript = PairingTranscript(
      fixture['fingerprint'] as String,
      fixture['hostId'] as String,
      fixture['clientId'] as String,
    );
    final phone = base64Decode(fixture['phoneNonce'] as String);
    final host = base64Decode(fixture['hostNonce'] as String);
    expect(transcript.commitment('phone', phone), fixture['phoneCommitment']);
    expect(transcript.commitment('host', host), fixture['hostCommitment']);
    expect(transcript.comparisonCode(phone, host), fixture['code']);
  });

  test(
    'shared barcode fixtures preserve code text and handle delivery status',
    () {
      final request = fixture['barcodeScan'] as Map<String, dynamic>;
      final invalid = fixture['barcodeWithControl'] as Map<String, dynamic>;
      final text = request['text'] as String;
      expect(text, '  00123 / café 🐈  ');
      expect(
        encodeMessage('barcode_scan', {'id': request['id'], 'text': text}),
        request,
      );
      expect(canTypeBarcode(text), isTrue);
      expect(canTypeBarcode(invalid['text'] as String), isFalse);
      expect(canTypeBarcode('🦀' * 1000), isTrue);
      expect(canTypeBarcode('🦀' * 1001), isFalse);
      expect(
        ScanDelivery.fromReply(
          decodeMessage(jsonEncode(fixture['barcodeTyped'])),
        ),
        ScanDelivery.typed,
      );
      expect(
        ScanDelivery.fromReply(
          decodeMessage(jsonEncode(fixture['barcodeRejected'])),
        ),
        ScanDelivery.invalidText,
      );
    },
  );

  test('shared quick action messages match Rust', () {
    final expected = fixture['quickRequest'] as Map<String, dynamic>;
    expect(
      encodeMessage('quick_request', {
        'id': expected['id'],
        'op': 'media',
        'key': MediaAction.playPause.key,
      }),
      expected,
    );
    expect(
      quickResponse(decodeMessage(jsonEncode(fixture['quickResult']))),
      isEmpty,
    );
    expect(
      () => quickResponse(decodeMessage(jsonEncode(fixture['quickRejected']))),
      throwsA(
        isA<QuickFailure>().having(
          (error) => error.code,
          'code',
          'favorite_missing',
        ),
      ),
    );
  });

  test(
    'clipboard fixtures preserve Unicode, whitespace, and bounded long text',
    () {
      final push = fixture['clipboardPush'] as Map<String, dynamic>;
      expect(push['text'], 'https://example.test/work?q=é\n  العربية 🐈\t  ');
      expect(
        encodeMessage('clipboard_push', {
          'id': push['id'],
          'text': push['text'],
        }),
        push,
      );
      final offer = fixture['clipboardOffer'] as Map<String, dynamic>;
      expect(decodeMessage(jsonEncode(offer), authenticated: true), offer);
      final long = jsonEncode({...offer, 'text': '"' * maxClipboardBytes});
      expect(
        decodeMessage(long, authenticated: true)['text'],
        '"' * maxClipboardBytes,
      );
      expect(() => decodeMessage(long), throwsA(isA<ProtocolFailure>()));
      expect(validClipboardText('\u0000'), isFalse);
      expect(validClipboardText('🐈' * (maxClipboardBytes ~/ 4 + 1)), isFalse);
    },
  );

  test('presentation commands and failure match the Windows fixture', () {
    final request = fixture['presentationRequest'] as Map<String, dynamic>;
    expect(
      encodeMessage('quick_request', {
        'id': request['id'],
        'op': 'presentation',
        'key': PresentationAction.toggleBlank.key,
      }),
      request,
    );
    expect(
      () => quickResponse(
        decodeMessage(jsonEncode(fixture['presentationUnavailable'])),
      ),
      throwsA(
        isA<QuickFailure>().having(
          (failure) => failure.code,
          'code',
          'presentation_unavailable',
        ),
      ),
    );
  });

  test('presentation timer formats minutes and hours', () {
    expect(formatElapsedTime(Duration.zero), '00:00');
    expect(formatElapsedTime(const Duration(seconds: 61)), '01:01');
    expect(formatElapsedTime(const Duration(seconds: 3661)), '1:01:01');
  });

  test('shared frame fixture and errors', () {
    expect(encodeMessage('ping', {'id': 4, 'test': true}), fixture['ping']);
    expect(decodeMessage(jsonEncode(fixture['pong'])), fixture['pong']);
    expect(
      () => decodeMessage('{"v":2,"type":"ping"}'),
      throwsA(
        isA<ProtocolFailure>().having(
          (error) => error.code,
          'code',
          'incompatible_version',
        ),
      ),
    );
    expect(() => decodeMessage('{"v":1}'), throwsA(isA<ProtocolFailure>()));
  });
}
