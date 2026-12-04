import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../data/start_menu.dart';

Future<String?> pickWindowsApp(BuildContext context) async {
  final choice = await showDialog<String>(
    context: context,
    builder: (_) => const _StartMenuPicker(),
  );
  if (choice != '') return choice;
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'Applications and shortcuts',
        extensions: ['exe', 'lnk'],
      ),
    ],
  );
  return file?.path;
}

class _StartMenuPicker extends StatefulWidget {
  const _StartMenuPicker();

  @override
  State<_StartMenuPicker> createState() => _StartMenuPickerState();
}

class _StartMenuPickerState extends State<_StartMenuPicker> {
  late final _apps = startMenuApps();
  String _query = '';

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add favorite app'),
    content: SizedBox(
      width: 440,
      height: 340,
      child: Column(
        children: [
          TextField(
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Search Start menu',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (value) =>
                setState(() => _query = value.trim().toLowerCase()),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: FutureBuilder(
              future: _apps,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                final matching =
                    snapshot.data
                        ?.where(
                          (app) => app.name.toLowerCase().contains(_query),
                        )
                        .toList() ??
                    const <StartMenuApp>[];
                if (matching.isEmpty) {
                  return const Center(
                    child: Text('No matching Start menu apps.'),
                  );
                }
                return ListView.builder(
                  itemCount: matching.length,
                  itemBuilder: (context, index) {
                    final app = matching[index];
                    return ListTile(
                      leading: const Icon(Icons.apps_outlined),
                      title: Text(app.name),
                      onTap: () => Navigator.pop(context, app.path),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      OutlinedButton(
        onPressed: () => Navigator.pop(context, ''),
        child: const Text('Browse files'),
      ),
    ],
  );
}
