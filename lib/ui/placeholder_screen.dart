import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'navigation.dart';
import 'widgets/common.dart';

/// Shown for modules scheduled in later development phases.
class PlaceholderScreen extends StatelessWidget {
  const PlaceholderScreen({super.key, required this.path});
  final String path;

  @override
  Widget build(BuildContext context) {
    final item = [...adminNav, ...salesmanNav].where((i) => i.path == path).firstOrNull;
    if (item == null) {
      return Scaffold(
        body: EmptyState(
          icon: Icons.explore_off_outlined,
          title: 'Page not found',
          action: FilledButton(onPressed: () => context.go('/'), child: const Text('Go to dashboard')),
        ),
      );
    }
    return PageScaffold(
      title: item.label,
      body: EmptyState(
        icon: item.icon,
        title: 'Coming in Phase ${item.phase}',
        message: '${item.label} is part of development Phase ${item.phase} and will be available in an upcoming release.',
      ),
    );
  }
}
