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
        onOpenDirectPath: onOpenDirectPath,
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
                      _DesktopTopBar(
                        controller: controller,
                        onOpenDirectPath: onOpenDirectPath,
                      ),
                      const Divider(height: 1),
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

class _DesktopTopBar extends StatefulWidget {
  const _DesktopTopBar({
    required this.controller,
    required this.onOpenDirectPath,
  });

  final AppController controller;
  final ValueChanged<String> onOpenDirectPath;

  @override
  State<_DesktopTopBar> createState() => _DesktopTopBarState();
}

class _DesktopTopBarState extends State<_DesktopTopBar> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          const Text(
            'Zonan',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: TextField(
              controller: _ctrl,
              onSubmitted: widget.onOpenDirectPath,
              decoration: const InputDecoration(
                hintText: 'Открыть файл, HTTPS URL или поток…',
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: () => widget.onOpenDirectPath(_ctrl.text),
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: const Text('Открыть'),
          ),
          const SizedBox(width: 8),
          ActionChip(
            avatar: Icon(
              c.profile.name == 'potato'
                  ? Icons.bolt_rounded
                  : Icons.tune_rounded,
              size: 16,
            ),
            label: Text(c.profile.label),
            onPressed: () => c.setProfile(c.profile.next),
          ),
        ],
      ),
    );
  }
}
