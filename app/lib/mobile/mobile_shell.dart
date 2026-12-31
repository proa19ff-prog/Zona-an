import 'package:flutter/material.dart';

import '../state/app_controller.dart';
import '../ui/catalog_views.dart';
import '../ui/settings_screen.dart';

class MobileShell extends StatelessWidget {
  const MobileShell({
    super.key,
    required this.controller,
    required this.onOpenEntry,
    required this.onOpenDirectPath,
    required this.onResume,
  });

  final AppController controller;
  final ValueChanged<CatalogEntry> onOpenEntry;
  final ValueChanged<String> onOpenDirectPath;
  final void Function(String source, String id, int positionMs) onResume;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final body = switch (controller.tabIndex) {
      0 => CatalogGridView(
        controller: controller,
        onOpenEntry: onOpenEntry,
        onOpenDirectPath: onOpenDirectPath,
      ),
      1 => ShelvesView(controller: controller, onResume: onResume),
      _ => SettingsView(controller: controller),
    };

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Icon(Icons.play_circle_fill_rounded, color: scheme.primary),
            const SizedBox(width: 8),
            const Text('Zonan', style: TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => controller.setProfile(controller.profile.next),
            child: Text(controller.profile.label),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(child: body),
          if (controller.statusMessage != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              color: scheme.surface,
              child: Text(
                controller.statusMessage!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: controller.tabIndex,
        onDestinationSelected: controller.setTab,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.explore_outlined),
            selectedIcon: Icon(Icons.explore_rounded),
            label: 'Каталог',
          ),
          NavigationDestination(
            icon: Icon(Icons.bookmarks_outlined),
            selectedIcon: Icon(Icons.bookmarks_rounded),
            label: 'Полки',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: 'Настройки',
          ),
        ],
      ),
    );
  }
}
