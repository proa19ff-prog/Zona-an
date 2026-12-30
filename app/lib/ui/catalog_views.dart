import 'package:flutter/material.dart';

import '../state/app_controller.dart';
import 'theme.dart';

class CatalogGridView extends StatelessWidget {
  const CatalogGridView({
    super.key,
    required this.controller,
    required this.onOpenEntry,
    required this.onOpenDirectPath,
    this.tv = false,
  });

  final AppController controller;
  final ValueChanged<CatalogEntry> onOpenEntry;
  final ValueChanged<String> onOpenDirectPath;
  final bool tv;

  @override
  Widget build(BuildContext context) {
    final items = controller.allCatalogItems;
    final crossAxis = tv ? 3 : null;
    final pad = tv ? 24.0 : 16.0;

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, pad, pad, 12),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  onChanged: controller.setSearch,
                  decoration: InputDecoration(
                    hintText: 'Поиск по каталогу и локальной библиотеке…',
                    prefixIcon: const Icon(Icons.search_rounded),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final q in ['2160p', '1080p', '720p', '360p'])
                      FilterChip(
                        label: Text(q),
                        selected: controller.qualityFilter == q,
                        onSelected: (_) => controller.setQualityFilter(q),
                      ),
                    FilterChip(
                      label: const Text('HDR'),
                      selected: controller.hdrOnly,
                      onSelected: controller.setHdrOnly,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (items.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Ничего не найдено. Попробуйте изменить фильтры или добавить папку в Настройках.',
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, pad),
            sliver: SliverGrid(
              gridDelegate: crossAxis != null
                  ? SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: crossAxis,
                      crossAxisSpacing: 16,
                      mainAxisSpacing: 16,
                      childAspectRatio: 1.55,
                    )
                  : const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 260,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      childAspectRatio: 1.35,
                    ),
              delegate: SliverChildBuilderDelegate(
                (context, index) => _CatalogCard(
                  entry: items[index],
                  tv: tv,
                  autofocus: tv && index == 0,
                  onTap: () => onOpenEntry(items[index]),
                ),
                childCount: items.length,
              ),
            ),
          ),
      ],
    );
  }
}

class _CatalogCard extends StatelessWidget {
  const _CatalogCard({
    required this.entry,
    required this.onTap,
    this.tv = false,
    this.autofocus = false,
  });

  final CatalogEntry entry;
  final VoidCallback onTap;
  final bool tv;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TvFocusFrame(
      autofocus: autofocus,
      onPressed: onTap,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: EdgeInsets.all(tv ? 18 : 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    entry.source == 'open-demo'
                        ? Icons.movie_filter_rounded
                        : (entry.kind == 'series'
                              ? Icons.tv_rounded
                              : Icons.video_file_rounded),
                    color: scheme.primary,
                    size: tv ? 28 : 22,
                  ),
                  const Spacer(),
                  if (entry.source == 'open-demo')
                    Text(
                      'DEMO',
                      style: TextStyle(
                        color: scheme.primary,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                ],
              ),
              const Spacer(),
              Text(
                entry.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: tv ? 20 : 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (entry.badgeLine.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  entry.badgeLine,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class ShelvesView extends StatelessWidget {
  const ShelvesView({
    super.key,
    required this.controller,
    required this.onResume,
  });

  final AppController controller;
  final void Function(String source, String id, int positionMs) onResume;

  @override
  Widget build(BuildContext context) {
    final sections = [
      ('Продолжить просмотр', controller.continueShelf),
      ('Закладки', controller.bookmarksShelf),
      ('История', controller.historyShelf),
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final (title, list) in sections) ...[
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                'Пока пусто',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            )
          else
            for (final item in list)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: Icon(
                    item.bookmarked
                        ? Icons.bookmark_rounded
                        : Icons.history_rounded,
                  ),
                  title: Text('${item.source} · ${item.id}'),
                  subtitle: Text(
                    'Позиция: ${_fmtMs(item.positionMs)}'
                    '${item.durationMs != null ? ' / ${_fmtMs(item.durationMs!)}' : ''}',
                  ),
                  trailing: FilledButton(
                    onPressed: () =>
                        onResume(item.source, item.id, item.positionMs),
                    child: const Text('Открыть'),
                  ),
                ),
              ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  static String _fmtMs(int ms) {
    final sec = ms ~/ 1000;
    final m = (sec ~/ 60).toString().padLeft(2, '0');
    final s = (sec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}
