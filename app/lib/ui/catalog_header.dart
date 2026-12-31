import 'package:flutter/material.dart';

import '../state/app_controller.dart';

class CatalogHeader extends StatelessWidget {
  const CatalogHeader({
    super.key,
    required this.controller,
    required this.onOpenDirectPath,
  });
  final AppController controller;
  final ValueChanged<String> onOpenDirectPath;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(19, 8, 7, 10),
      child: Row(
        children: [
          CustomPaint(size: const Size(30, 28), painter: _Mark(scheme.primary)),
          const SizedBox(width: 8),
          const Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                'Zonan',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -1,
                ),
              ),
            ),
          ),
          if (controller.tabIndex == 0)
            IconButton(
              tooltip: controller.compactCatalog
                  ? 'Крупные обложки'
                  : 'Компактная сетка',
              onPressed: controller.toggleCatalogLayout,
              icon: Icon(
                controller.compactCatalog
                    ? Icons.view_agenda_outlined
                    : Icons.grid_view_rounded,
              ),
            ),
          if (controller.tabIndex == 0)
            CatalogTools(
              controller: controller,
              onOpenDirectPath: onOpenDirectPath,
            ),
        ],
      ),
    );
  }
}

class _Mark extends CustomPainter {
  const _Mark(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(3, 2)
      ..lineTo(23, 2)
      ..quadraticBezierTo(29, 2, 26, 7)
      ..lineTo(14, 19)
      ..lineTo(29, 19)
      ..lineTo(26, 26)
      ..lineTo(5, 26)
      ..quadraticBezierTo(0, 26, 3, 21)
      ..lineTo(15, 9)
      ..lineTo(0, 9)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Mark old) => old.color != color;
}

class CatalogTools extends StatelessWidget {
  const CatalogTools({
    super.key,
    required this.controller,
    required this.onOpenDirectPath,
  });
  final AppController controller;
  final ValueChanged<String> onOpenDirectPath;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Открыть файл или ссылку',
          onPressed: () async {
            String path = '';
            final result = await showDialog<String>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Открыть видео'),
                content: TextField(
                  autofocus: true,
                  onChanged: (v) => path = v,
                  onSubmitted: (v) => Navigator.pop(ctx, v),
                  decoration: const InputDecoration(
                    hintText: 'Путь к файлу или URL',
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Отмена'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, path),
                    child: const Text('Открыть'),
                  ),
                ],
              ),
            );
            if (result != null && result.trim().isNotEmpty && context.mounted) {
              onOpenDirectPath(result);
            }
          },
          icon: const Icon(Icons.add_rounded, size: 28),
        ),
        IconButton(
          tooltip: controller.searchOpen ? 'Закрыть поиск' : 'Поиск',
          onPressed: controller.toggleSearch,
          icon: Icon(
            controller.searchOpen ? Icons.close_rounded : Icons.search_rounded,
            size: 28,
          ),
        ),
        IconButton(
          tooltip: 'Фильтры',
          onPressed: () => _filter(context),
          icon: Badge(
            isLabelVisible: controller.filtered,
            backgroundColor: accent,
            child: Icon(
              Icons.tune_rounded,
              color: controller.filtered ? accent : null,
            ),
          ),
        ),
      ],
    );
  }

  void _filter(BuildContext context) {
    String? selected = controller.qualityFilter;
    var hdr = controller.hdrOnly;
    final options =
        <String>{
          for (final item in controller.library) ...[
            if (item.quality != null) item.quality!,
            ...item.qualities,
          ],
          ?selected,
        }.toList()..sort(
          (a, b) => (int.tryParse(b.split('p').first) ?? 0).compareTo(
            int.tryParse(a.split('p').first) ?? 0,
          ),
        );
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (context, change) => SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              22,
              0,
              22,
              22 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Фильтры',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => change(() {
                        selected = null;
                        hdr = false;
                      }),
                      child: const Text('Сбросить'),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                const Text(
                  'Качество',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final option in [null, ...options])
                      ChoiceChip(
                        label: Text(option ?? 'Любое'),
                        selected: option == selected,
                        onSelected: (_) => change(() => selected = option),
                      ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Только HDR'),
                  value: hdr,
                  onChanged: (v) => change(() => hdr = v),
                ),
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: () {
                    controller.applyFilters(selected, hdr);
                    Navigator.pop(ctx);
                  },
                  child: const Text('Применить'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
