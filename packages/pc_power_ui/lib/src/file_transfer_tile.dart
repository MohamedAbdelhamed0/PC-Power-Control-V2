import 'package:flutter/material.dart';

class FileTransferTile extends StatelessWidget {
  const FileTransferTile({
    super.key,
    required this.name,
    required this.detail,
    required this.outgoing,
    required this.bytes,
    required this.total,
    this.onCancel,
  });

  final String name, detail;
  final bool outgoing;
  final int bytes, total;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(
      outgoing ? Icons.upload_file_outlined : Icons.download_outlined,
    ),
    title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$detail · ${fileSize(bytes)} / ${fileSize(total)}'),
        if (onCancel != null && total > 0) ...[
          const SizedBox(height: 6),
          LinearProgressIndicator(value: (bytes / total).clamp(0.0, 1.0)),
        ],
      ],
    ),
    trailing: onCancel == null
        ? null
        : IconButton(
            tooltip: 'Cancel transfer',
            onPressed: onCancel,
            icon: const Icon(Icons.close_rounded),
          ),
  );
}

String fileSize(int bytes) {
  var value = bytes.toDouble();
  for (final unit in ['B', 'KiB', 'MiB', 'GiB', 'TiB', 'PiB', 'EiB']) {
    if (value < 1024 || unit == 'EiB') {
      return '${value.toStringAsFixed(unit == 'B' || value >= 100 ? 0 : 1)} $unit';
    }
    value /= 1024;
  }
  return '$bytes B';
}
