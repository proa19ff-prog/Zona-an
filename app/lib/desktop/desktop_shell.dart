import 'package:flutter/material.dart';

import '../state/app_controller.dart';
import '../ui/catalog_views.dart';
import '../ui/settings_screen.dart';

class DesktopShell extends StatelessWidget {
  const DesktopShell({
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
        onResume: onResume,
      ),
      1 => ShelvesView(controller: controller, onResume: onResume),
      _ => SettingsView(controller: controller),
    };

    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: Row(
              children: [
                NavigationRail(
                  selectedIndex: controller.tabIndex,
                  onDestinationSelected: controller.setTab,
                  labelType: NavigationRailLabelType.all,
                  leading: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Icon(
                      Icons.play_circle_fill_rounded,
                      color: scheme.primary,
                      size: 34,
                    ),
                  ),
                  destinations: const [
                    NavigationRailDestination(
                      icon: Icon(Icons.explore_outlined),
                      selectedIcon: Icon(Icons.explore_rounded),
                      label: Text('Каталог'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.bookmarks_outlined),
                      selectedIcon: Icon(Icons.bookmarks_rounded),
                      label: Text('Полки'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.settings_outlined),
                      selectedIcon: Icon(Icons.settings_rounded),
                      label: Text('Настройки'),
                    ),
                  ],
                ),
                const VerticalDivider(width: 1),
                Expanded(
                  child: Column(
                    children: [
                      CatalogHeader(
                        controller: controller,
                        onOpenDirectPath: onOpenDirectPath,
                      ),
                      Expanded(child: body),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (controller.statusMessage != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              color: scheme.surface,
              child: Text(
                controller.statusMessage!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }
}
