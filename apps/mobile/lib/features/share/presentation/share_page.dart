import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../../clipboard/domain/clipboard_transfer.dart';
import '../../connection/controller/connection_controller.dart';
import '../../discovery/domain/discovery.dart';
import '../controller/share_controller.dart';
import '../domain/shared_items.dart';

class SharePage extends ConsumerStatefulWidget {
  const SharePage({super.key, required this.share});
  final SharedItems share;

  @override
  ConsumerState<SharePage> createState() => _SharePageState();
}

class _SharePageState extends ConsumerState<SharePage> {
  String? _selected;
  String? _deliveryPc;
  bool _sending = false;
  bool _textSent = false;
  final _queued = <String>{};
  final _errors = <String>[];

  bool get _complete =>
      _queued.length == widget.share.files.length &&
      (widget.share.text == null || _textSent);

  Future<void> _send(NearbyPc pc) async {
    setState(() {
      _sending = true;
      _selected = pc.id;
      _errors.clear();
    });
    final sender = ref.read(shareSenderProvider);
    try {
      final connection = await sender.connect(pc);
      if (widget.share.files.isNotEmpty && !connection.filesAvailable) {
        _errors.add('This Windows app does not support file transfers.');
      } else {
        for (final file in widget.share.files.where(
          (file) => !_queued.contains(file.id),
        )) {
          try {
            await sender.file(pc, file);
            _queued.add(file.id);
            _deliveryPc = pc.id;
          } catch (_) {
            _errors.add(
              'Couldn’t prepare ${file.name}. Share it again from the source app if access expired.',
            );
          }
        }
      }
      if (widget.share.text case final text? when !_textSent) {
        try {
          await sender.text(pc, text);
          _textSent = true;
        } on ClipboardFailure catch (error) {
          if (error.code == 'unconfirmed') _deliveryPc = pc.id;
          _errors.add(error.message);
        }
      }
    } on StateError catch (error) {
      _errors.add(error.message);
    } catch (_) {
      _errors.add('Could not send this share. Try again.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final targets = ref.watch(shareTargetsProvider);
    ref.watch(shareSenderProvider);
    final active = ref.read(connectionProvider.notifier).activePc;
    final items = widget.share;
    final hasContents = items.text != null || items.files.isNotEmpty;
    return PopScope(
      canPop: !_sending,
      child: Scaffold(
        appBar: AppBar(title: const Text('Send to PC')),
        body: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              if (items.issue case final issue?) ...[
                EmptyPanel(
                  icon: Icons.info_outline,
                  title: 'Share details',
                  description: issue,
                ),
                const SizedBox(height: 12),
              ],
              if (hasContents) ...[
                if (items.text case final text?) ...[
                  PcPanel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SectionTitle('Clipboard text'),
                        const SizedBox(height: 8),
                        Text(
                          text,
                          maxLines: 5,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                for (final file in items.files) ...[
                  DeviceTile(
                    icon: Icons.insert_drive_file_outlined,
                    title: file.name,
                    detail: _queued.contains(file.id)
                        ? 'Queued'
                        : 'Shared file',
                  ),
                  const SizedBox(height: 8),
                ],
                const SizedBox(height: 8),
                ...targets.when(
                  loading: () => [const LinearProgressIndicator()],
                  error: (_, _) => [const Text('Could not load paired PCs.')],
                  data: (available) {
                    final chosen = _deliveryPc ?? _selected ?? active?.id;
                    final selected =
                        available.where((pc) => pc.id == chosen).firstOrNull ??
                        (_deliveryPc == null && available.length == 1
                            ? available.single
                            : null);
                    return [
                      if (_complete) ...[
                        if (_queued.isNotEmpty)
                          Text(
                            '${_queued.length} file${_queued.length == 1 ? '' : 's'} queued. Follow progress in Files.',
                          ),
                        if (_textSent)
                          const Text('Text copied to the Windows clipboard.'),
                      ] else if (available.isEmpty)
                        const EmptyPanel(
                          icon: Icons.desktop_windows_outlined,
                          title: 'No paired PCs nearby',
                          description:
                              'Pair a PC in Nearby PCs and start hosting on Windows.',
                        )
                      else ...[
                        DropdownButton<String>(
                          isExpanded: true,
                          value: selected?.id,
                          hint: const Text('Choose a paired PC'),
                          onChanged: _sending || _deliveryPc != null
                              ? null
                              : (id) => setState(() => _selected = id),
                          items: [
                            for (final pc in available)
                              DropdownMenuItem(
                                value: pc.id,
                                child: Text(pc.name),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _sending || selected == null
                              ? null
                              : () => _send(selected),
                          icon: const Icon(Icons.send_outlined),
                          label: Text(_sending ? 'Sending…' : 'Send to PC'),
                        ),
                      ],
                    ];
                  },
                ),
                if (_sending) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                ],
                for (final error in _errors)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ],
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _sending ? null : () => context.pop(),
                child: Text(_complete ? 'Done' : 'Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
