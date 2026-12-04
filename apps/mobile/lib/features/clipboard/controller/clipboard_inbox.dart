import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/clipboard_transfer.dart';

final clipboardInboxProvider =
    NotifierProvider<ClipboardInbox, PendingClipboard?>(ClipboardInbox.new);

class PendingClipboard {
  const PendingClipboard(this.pcId, this.pcName, this.offer, this.reply);
  final String pcId, pcName;
  final ClipboardOffer offer;
  final void Function(String, String) reply;
}

class ClipboardInbox extends Notifier<PendingClipboard?> {
  bool _foreground = false;

  @override
  PendingClipboard? build() => null;

  void setForeground(bool foreground) => _foreground = foreground;

  Future<void> receive(PendingClipboard item) async {
    if (!validClipboardText(item.offer.text)) {
      item.reply(item.offer.id, 'failed');
      return;
    }
    if (state case final old?) {
      old.reply(old.offer.id, 'discarded');
    }
    state = item;
    if (!_foreground || !await copy(item)) {
      if (ref.mounted && identical(state, item)) {
        item.reply(item.offer.id, 'pending');
      }
    }
  }

  Future<bool> copy(PendingClipboard item) async {
    if (!identical(state, item)) return false;
    try {
      await Clipboard.setData(ClipboardData(text: item.offer.text));
    } catch (_) {
      return false;
    }
    item.reply(item.offer.id, 'copied');
    if (ref.mounted && identical(state, item)) state = null;
    return true;
  }

  void discard(PendingClipboard item) {
    if (!identical(state, item)) return;
    item.reply(item.offer.id, 'discarded');
    state = null;
  }

  void forget(String pcId) {
    if (state case final item? when item.pcId == pcId) discard(item);
  }
}
