import 'dart:convert';

const maxClipboardBytes = 32 * 1024;
const maxClipboardFrame = maxClipboardBytes * 2 + 256;
final _invalidPlainText = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]');

bool validClipboardText(String text) =>
    text.isNotEmpty &&
    !_invalidPlainText.hasMatch(text) &&
    utf8.encode(text).length <= maxClipboardBytes;

class ClipboardOffer {
  const ClipboardOffer(this.id, this.text);
  final String id, text;
}

class ClipboardFailure implements Exception {
  const ClipboardFailure(this.code);
  final String code;

  String get message => switch (code) {
    'invalid_text' => 'Copy up to 32 KiB of plain text or a link.',
    'empty' => 'Copy some text or a link first.',
    'clipboard_busy' => 'Windows could not open the clipboard. Try again.',
    'unconfirmed' =>
      'Windows did not confirm the copy. Check the PC clipboard.',
    'unavailable' =>
      'Connect to an updated Windows app to send clipboard text.',
    _ => 'Could not access the clipboard.',
  };
}

abstract interface class ClipboardSession {
  Stream<ClipboardOffer> get clipboardOffers;
  Future<void> sendClipboard(String text);
  void acknowledgeClipboard(String id, String status);
}
