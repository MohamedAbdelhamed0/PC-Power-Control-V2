import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../../host/controller/host_controller.dart';
import '../../host/domain/host.dart';
import '../../host/presentation/host_content_page.dart';
import '../domain/quick_settings.dart';
import 'start_menu_picker.dart';

class QuickSettingsPage extends ConsumerStatefulWidget {
  const QuickSettingsPage({super.key});

  @override
  ConsumerState<QuickSettingsPage> createState() => _QuickSettingsPageState();
}

class _QuickSettingsPageState extends ConsumerState<QuickSettingsPage> {
  Future<void> _addApp() async {
    final path = await pickWindowsApp(context);
    if (mounted && path != null) {
      await ref.read(hostProvider.notifier).quick('quick_add', {'path': path});
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(hostProvider);
    final controller = ref.read(hostProvider.notifier);
    final settings = view.status?.quickSettings;
    return HostContentPage(
      title: 'Apps & routine',
      description:
          'Save favorite Windows apps and choose which ones open together.',
      view: view,
      children: [
        if (settings == null)
          if (view.busy)
            const LinearProgressIndicator()
          else ...[
            const EmptyPanel(
              icon: Icons.apps_outlined,
              title: 'Apps unavailable',
              description:
                  'Start or update the PC Power Control host to manage favorite apps.',
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: controller.load,
                child: const Text('Retry host'),
              ),
            ),
          ]
        else ...[
          _RoutinePanel(
            settings: settings,
            phones: view.status!.phones,
            busy: view.busy,
            controller: controller,
          ),
          const SizedBox(height: 24),
          const SectionTitle('Favorite apps'),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: view.busy ? null : _addApp,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add app'),
            ),
          ),
          const SizedBox(height: 12),
          if (settings.favorites.isEmpty)
            const EmptyPanel(
              icon: Icons.apps_rounded,
              title: 'No favorite apps',
              description:
                  'Pick a Windows executable or a Start menu shortcut.',
            ),
          for (final app in settings.favorites) ...[
            PcPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DeviceTile(
                    icon: Icons.apps_rounded,
                    title: app.name,
                    detail: app.path,
                    trailing: PopupMenuButton<String>(
                      enabled: !view.busy,
                      tooltip: 'Actions for ${app.name}',
                      onSelected: (action) =>
                          controller.quick(action, {'appId': app.id}),
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: 'quick_open',
                          child: Text('Open app'),
                        ),
                        PopupMenuItem(
                          value: 'quick_remove',
                          child: Text('Remove favorite'),
                        ),
                      ],
                    ),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: app.inRoutine,
                    title: const Text('Include in work routine'),
                    onChanged: view.busy
                        ? null
                        : (included) => controller.quick('quick_include', {
                            'appId': app.id,
                            'included': included == true,
                          }),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ],
    );
  }
}

class _RoutinePanel extends StatefulWidget {
  const _RoutinePanel({
    required this.settings,
    required this.phones,
    required this.busy,
    required this.controller,
  });

  final QuickSettings settings;
  final List<PairedPhone> phones;
  final bool busy;
  final HostController controller;

  @override
  State<_RoutinePanel> createState() => _RoutinePanelState();
}

class _RoutinePanelState extends State<_RoutinePanel> {
  RoutineTrigger? _draftTrigger;
  String? _draftPhone;

  @override
  void didUpdateWidget(_RoutinePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.settings.trigger != oldWidget.settings.trigger ||
        widget.settings.phoneId != oldWidget.settings.phoneId) {
      _draftTrigger = null;
      _draftPhone = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final trigger = _draftTrigger ?? settings.trigger;
    final phone = _draftPhone ?? settings.phoneId;
    final selected = widget.phones
        .where((item) => item.id == phone)
        .firstOrNull;
    final phoneId = trigger == RoutineTrigger.android ? selected?.id : null;
    final valid = trigger != RoutineTrigger.android || phoneId != null;
    final changed = trigger != settings.trigger || phoneId != settings.phoneId;
    final count = settings.favorites.where((app) => app.inRoutine).length;
    return PcPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionTitle(
            'Work routine',
            description: count == 0
                ? 'Choose the apps to open together.'
                : '$count app${count == 1 ? '' : 's'} selected',
          ),
          const SizedBox(height: 12),
          const Text('Run automatically'),
          DropdownButton<RoutineTrigger>(
            value: trigger,
            isExpanded: true,
            onChanged: widget.busy
                ? null
                : (value) => setState(() => _draftTrigger = value),
            items: [
              for (final trigger in RoutineTrigger.values)
                DropdownMenuItem(value: trigger, child: Text(trigger.label)),
            ],
          ),
          if (trigger == RoutineTrigger.android) ...[
            DropdownButton<String>(
              value: phoneId,
              hint: Text(
                widget.phones.isEmpty
                    ? 'Pair a phone first'
                    : 'Choose a paired phone',
              ),
              isExpanded: true,
              onChanged: widget.busy || widget.phones.isEmpty
                  ? null
                  : (id) => setState(() => _draftPhone = id),
              items: [
                for (final phone in widget.phones)
                  DropdownMenuItem(value: phone.id, child: Text(phone.name)),
              ],
            ),
            const Text('Runs on the first connection after you open Android.'),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: widget.busy || count == 0
                    ? null
                    : () => widget.controller.quick('quick_run'),
                icon: const Icon(Icons.playlist_play_rounded),
                label: const Text('Run work routine'),
              ),
              OutlinedButton(
                onPressed: widget.busy || !valid || !changed
                    ? null
                    : () => widget.controller.quick('quick_startup', {
                        'startup': {'mode': trigger.name, 'clientId': ?phoneId},
                      }),
                child: const Text('Save trigger'),
              ),
            ],
          ),
          if (settings.lastOpened case final opened?) ...[
            const SizedBox(height: 12),
            Text('${opened == 1 ? '1 app opened' : '$opened apps opened'}.'),
            if (settings.lastFailed.isNotEmpty)
              Text('Couldn’t open ${settings.lastFailed.join(', ')}.'),
          ],
        ],
      ),
    );
  }
}
