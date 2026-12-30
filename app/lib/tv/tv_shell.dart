import 'package:flutter/material.dart';

import '../state/app_controller.dart';
import '../ui/catalog_views.dart';
import '../ui/settings_screen.dart';
import '../ui/theme.dart';

/// 10-foot TV layout with overscan-safe 48 px margins, high-contrast D-pad
/// focus rings (zero blur), and predictable traversal order.
class TvShell extends StatelessWidget {
  const TvShell({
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
    final tabs = [
      (0, 'Каталог', Icons.explore_rounded),
      (1, 'Полки', Icons.bookmarks_rounded),
      (2, 'Настройки', Icons.settings_rounded),
    ];
    final body = switch (controller.tabIndex) {
      0 => CatalogGridView(
        controller: controller,
        onOpenEntry: onOpenEntry,
        onOpenDirectPath: onOpenDirectPath,
        tv: true,
      ),
      1 => ShelvesView(controller: controller, onResume: onResume),
      _ => SettingsView(controller: controller, tv: true),
    };

    return Scaffold(
      body: SafeArea(
        minimum: const EdgeInsets.all(48),
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Column(
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                runSpacing: 8,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.play_circle_fill_rounded,
                        color: scheme.primary,
                        size: 38,
                      ),
                      const SizedBox(width: 10),
                      const Text(
                        'Zonan',
                        style: TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.8,
                        ),
                      ),
                    ],
                  ),
                  for (final (idx, label, icon) in tabs)
                    TvFocusFrame(
                      onPressed: () => controller.setTab(idx),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: controller.tabIndex == idx
                              ? scheme.primary.withValues(alpha: 0.18)
                              : scheme.surface,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(icon, size: 20),
                            const SizedBox(width: 6),
                            Text(
                              label,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  TvFocusFrame(
                    onPressed: () =>
                        controller.setProfile(controller.profile.next),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        controller.profile.label,
                        style: const TextStyle(fontSize: 15),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }
}
