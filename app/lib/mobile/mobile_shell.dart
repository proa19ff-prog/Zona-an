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
        onResume: onResume,
        onOpenEntry: onOpenEntry,
      ),
      1 => ShelvesView(controller: controller, onResume: onResume),
      _ => SettingsView(controller: controller),
    };

    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (controller.tabIndex == 0)
              CatalogHeader(
                controller: controller,
                onOpenDirectPath: onOpenDirectPath,
              )
            else
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
                  child: Text(
                    controller.tabIndex == 1 ? 'Моё' : 'Настройки',
                    style: const TextStyle(
                      fontSize: 29,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.9,
                    ),
                  ),
                ),
              ),
            Expanded(child: body),
            if (controller.statusMessage != null &&
                (controller.tabIndex == 2 ||
                    controller.statusMessage!.startsWith('Ошибка')))
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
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
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: Theme.of(context).dividerColor, width: .6),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                for (final (index, label, icon, selected) in const [
                  (0, 'Главная', Icons.home_outlined, Icons.home_rounded),
                  (
                    1,
                    'Моё',
                    Icons.bookmark_border_rounded,
                    Icons.bookmark_rounded,
                  ),
                  (
                    2,
                    'Настройки',
                    Icons.settings_outlined,
                    Icons.settings_rounded,
                  ),
                ])
                  Expanded(
                    child: Builder(
                      builder: (context) {
                        final active = controller.tabIndex == index;
                        final color = active
                            ? scheme.primary
                            : scheme.onSurface.withValues(alpha: .66);
                        return Semantics(
                          selected: active,
                          button: true,
                          child: InkWell(
                            onTap: () {
                              FocusManager.instance.primaryFocus?.unfocus();
                              controller.setTab(index);
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    active ? selected : icon,
                                    color: color,
                                    size: 26,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: color,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
