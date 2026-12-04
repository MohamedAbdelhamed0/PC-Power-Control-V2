import 'package:flutter/material.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

import '../controller/host_controller.dart';

class HostContentPage extends StatelessWidget {
  const HostContentPage({
    super.key,
    required this.title,
    required this.view,
    required this.children,
    this.description,
  });

  final String title;
  final String? description;
  final HostView view;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      padding: EdgeInsets.all(constraints.maxWidth >= 720 ? 32 : 20),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionTitle(title, description: description),
              const SizedBox(height: 20),
              if (view.error case final error?) ...[
                EmptyPanel(
                  icon: Icons.error_outline_rounded,
                  title: 'Host error',
                  description: error,
                ),
                const SizedBox(height: 16),
              ],
              ...children,
            ],
          ),
        ),
      ),
    ),
  );
}
