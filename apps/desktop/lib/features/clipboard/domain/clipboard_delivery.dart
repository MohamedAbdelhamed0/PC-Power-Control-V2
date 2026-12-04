class ClipboardDelivery {
  const ClipboardDelivery(this.phone, this.status);
  final String phone, status;

  String get message => switch (status) {
    'copied' => '$phone copied the text.',
    'pending' => '$phone has the text. Open Clipboard on the phone to copy it.',
    'unconfirmed' => '$phone did not confirm the copy.',
    'failed' => '$phone could not copy the text.',
    'discarded' => '$phone dismissed the text.',
    _ => 'Sending text to $phone…',
  };
}

abstract interface class HostClipboard {
  Future<void> sendClipboard(String phoneId, String text);
}
