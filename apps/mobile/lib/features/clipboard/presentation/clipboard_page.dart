import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../../../ui/mobile_widgets.dart';
import '../../connection/controller/connection_controller.dart';
import '../../connection/domain/connection.dart';
import '../controller/clipboard_inbox.dart';
import '../domain/clipboard_transfer.dart';

typedef ClipboardDestination = ({String pcId, String pcName});

class ClipboardPage extends ConsumerStatefulWidget {
  const ClipboardPage({super.key, required this.pc});
  final ClipboardDestination pc;

  @override
  ConsumerState<ClipboardPage> createState() => _ClipboardPageState();
}

class _ClipboardPageState extends ConsumerState<ClipboardPage> {
  bool _busy = false;
  String? _message;
  bool _failed = false;

  Future<void> _send() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    String message;
    var failed = false;
    try {
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (text == null || text.isEmpty) throw const ClipboardFailure('empty');
      if (!mounted) return;
      await ref
          .read(connectionProvider.notifier)
          .sendClipboard(widget.pc.pcId, text);
      message = 'Text copied to Windows.';
    } on ClipboardFailure catch (error) {
      failed = true;
      message = error.message;
    } catch (_) {
      failed = true;
      message = 'Could not read the phone clipboard.';
    }
    if (mounted) {
      setState(() {
        _message = message;
        _failed = failed;
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final connection = ref.watch(connectionProvider);
    final current = ref.read(connectionProvider.notifier).activePc?.id;
    final pending = ref.watch(clipboardInboxProvider);
    final connected =
        current == widget.pc.pcId &&
        connection.phase == ConnectionPhase.connected &&
        connection.clipboardAvailable;
    return MobilePage(
      title: const Text('Clipboard'),
      children: [
        MobileHeader(
          icon: Icons.content_paste_outlined,
          title: widget.pc.pcName,
          detail: 'Send plain text or links copied on this phone.',
          status: connected ? 'Connected' : 'Clipboard unavailable',
          active: connected,
          child: FilledButton.icon(
            onPressed: connected && !_busy ? _send : null,
            icon: const Icon(Icons.outbox_outlined),
            label: Text(_busy ? 'Sending…' : 'Send clipboard to PC'),
          ),
        ),
        if (_message case final message?) ...[
          const SizedBox(height: 12),
          MobileNotice(
            message,
            error: _failed,
            icon: _failed ? null : Icons.check_circle_outline_rounded,
          ),
        ],
        if (pending != null && pending.pcId == widget.pc.pcId) ...[
          const SizedBox(height: 16),
          PcPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionTitle('Text from ${pending.pcName}'),
                const SizedBox(height: 8),
                Text(
                  pending.offer.text,
                  maxLines: 5,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () async {
                        final copied = await ref
                            .read(clipboardInboxProvider.notifier)
                            .copy(pending);
                        if (mounted) {
                          setState(() {
                            _failed = !copied;
                            _message = copied
                                ? 'Text copied on this phone.'
                                : 'Could not copy the text.';
                          });
                        }
                      },
                      icon: const Icon(Icons.copy_outlined),
                      label: const Text('Copy on phone'),
                    ),
                    OutlinedButton(
                      onPressed: () => ref
                          .read(clipboardInboxProvider.notifier)
                          .discard(pending),
                      child: const Text('Dismiss'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
