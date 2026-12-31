import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../state/app_controller.dart';
import 'artwork.dart';
import 'theme.dart';
export 'catalog_header.dart';

typedef ResumeVideo = void Function(String source, String id, int positionMs);

class CatalogGridView extends StatelessWidget {
  const CatalogGridView({
    super.key,
    required this.controller,
    required this.onOpenEntry,
    required this.onResume,
    this.tv = false,
  });

  final AppController controller;
  final ValueChanged<CatalogEntry> onOpenEntry;
  final ResumeVideo onResume;
  final bool tv;

  @override
  Widget build(BuildContext context) {
    final items = controller.allCatalogItems;
    if (items.length == 2 && items.every((e) => e.source == 'open-demo')) {
      items.sort((a, b) => (b.year ?? 0).compareTo(a.year ?? 0));
    }
    final pad = tv ? 6.0 : 16.0;
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 580;
        final dense = !tv && controller.compactCatalog;
        final cols = dense
            ? (box.maxWidth / 164).floor().clamp(
                box.maxWidth >= 280 ? 2 : 1,
                10,
              )
            : compact
            ? 1
            : math.min(
                math.max(2, items.length),
                math.max(2, (box.maxWidth / 320).floor()),
              );
        final available = (box.maxWidth - 2 * pad - 14 * (cols - 1)) / cols;
        // Let two titles fit on a tall phone and keep the play button on
        // screen in landscape. The keyboard must not resize the artwork.
        final viewport =
            box.maxHeight + MediaQuery.viewInsetsOf(context).bottom;
        final height = dense
            ? available * 1.29 + MediaQuery.textScalerOf(context).scale(52) + 10
            : compact
            ? math.min(available * .96, (viewport - 36) / 2).clamp(240.0, 430.0)
            : math
                  .min(available * (tv ? .65 : .86), viewport - 20)
                  .clamp(184.0, 540.0);
        return CustomScrollView(
          key: PageStorageKey(dense ? 'catalog-compact' : 'catalog-large'),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            if (controller.searchOpen || controller.filtered)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 0, pad, 12),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (controller.searchOpen)
                        TextFormField(
                          autofocus: true,
                          initialValue: controller.searchQuery,
                          onChanged: controller.setSearch,
                          textInputAction: TextInputAction.search,
                          decoration: const InputDecoration(
                            hintText: 'Название фильма или сериала',
                            prefixIcon: Icon(Icons.search_rounded),
                          ),
                        ),
                      if (controller.filtered)
                        Wrap(
                          spacing: 8,
                          children: [
                            if (controller.qualityFilter case final String q)
                              InputChip(
                                label: Text(q),
                                onDeleted: () => controller.applyFilters(
                                  null,
                                  controller.hdrOnly,
                                ),
                              ),
                            if (controller.hdrOnly)
                              InputChip(
                                label: const Text('HDR'),
                                onDeleted: () => controller.applyFilters(
                                  controller.qualityFilter,
                                  false,
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            if (items.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.search_off_rounded, size: 42),
                        const SizedBox(height: 16),
                        Text(
                          controller.filtered ||
                                  controller.searchQuery.isNotEmpty
                              ? 'Ничего не найдено'
                              : 'Каталог пуст',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 14),
                        if (controller.filtered ||
                            controller.searchQuery.isNotEmpty)
                          TextButton(
                            onPressed: () {
                              if (controller.searchOpen) {
                                controller.toggleSearch();
                              }
                              controller.applyFilters(
                                null,
                                false,
                                clearSearch: true,
                              );
                            },
                            child: const Text('Показать все фильмы'),
                          )
                        else
                          TextButton(
                            onPressed: () => controller.setTab(2),
                            child: const Text('Добавить папку в настройках'),
                          ),
                      ],
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 4, pad, 16),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 14,
                    mainAxisExtent: height,
                  ),
                  delegate: SliverChildBuilderDelegate((context, i) {
                    return _MovieCover(
                      e: items[i],
                      controller: controller,
                      onOpenEntry: onOpenEntry,
                      onResume: onResume,
                      dense: dense,
                      tv: tv,
                      first: i == 0,
                      available: available,
                    );
                  }, childCount: items.length),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _MovieCover extends StatelessWidget {
  const _MovieCover({
    required this.e,
    required this.controller,
    required this.onOpenEntry,
    required this.onResume,
    required this.dense,
    required this.tv,
    required this.first,
    required this.available,
  });
  final CatalogEntry e;
  final AppController controller;
  final ValueChanged<CatalogEntry> onOpenEntry;
  final ResumeVideo onResume;
  final bool dense, tv, first;
  final double available;

  @override
  Widget build(BuildContext context) {
    final progress = controller.continueShelf
        .where((p) => p.source == e.source && p.id == e.id)
        .firstOrNull;
    final duration = progress?.durationMs ?? 0;
    void play() => onResume(e.source, e.id, progress?.positionMs ?? 0);
    if (dense) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(15),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Artwork(e, thumbnail: true),
                  Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      onTap: () => onOpenEntry(e),
                      child: Semantics(label: e.title, button: true),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    child: BookmarkButton(e, controller),
                  ),
                  Positioned(
                    bottom: 6,
                    left: 6,
                    child: IconButton.filled(
                      tooltip: progress == null
                          ? 'Смотреть ${e.title}'
                          : 'Продолжить ${e.title}',
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                      ),
                      onPressed: play,
                      icon: const Icon(Icons.play_arrow_rounded),
                    ),
                  ),
                  if (duration > 0)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: progress!.positionMs / duration,
                        color: kAccent,
                        backgroundColor: Colors.white24,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          InkWell(
            onTap: () => onOpenEntry(e),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  e.title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  e.compactCaption,
                  style: Theme.of(context).textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      );
    }
    final card = ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Artwork(e),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  Color(0x10000000),
                  Color(0xEB07080B),
                ],
                stops: [0, .48, 1],
              ),
            ),
          ),
          Positioned.fill(
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: () => onOpenEntry(e),
                canRequestFocus: !tv,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(19, 12, 17, 20),
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                e.title,
                                style: TextStyle(
                                  fontSize: available < 310 ? 23 : 30,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                  height: 1.04,
                                  letterSpacing: -.85,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (e.caption.isNotEmpty) ...[
                                const SizedBox(height: 7),
                                Text(
                                  e.caption,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (!tv)
                          IconButton.filled(
                            tooltip: progress == null
                                ? 'Смотреть ${e.title}'
                                : 'Продолжить ${e.title}',
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: const Color(0xff121215),
                              fixedSize: const Size.square(50),
                            ),
                            icon: const Icon(
                              Icons.play_arrow_rounded,
                              size: 32,
                            ),
                            onPressed: play,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (!tv)
            Positioned(right: 6, top: 6, child: BookmarkButton(e, controller)),
          if (duration > 0)
            Positioned(
              left: 18,
              right: 18,
              bottom: 6,
              child: LinearProgressIndicator(
                minHeight: 3,
                value: progress!.positionMs / duration,
                color: kAccent,
                backgroundColor: Colors.white24,
              ),
            ),
        ],
      ),
    );
    if (!tv) return card;
    return TvFocusFrame(
      autofocus: first,
      borderRadius: 24,
      onPressed: () => onOpenEntry(e),
      child: card,
    );
  }
}

class ShelvesView extends StatefulWidget {
  const ShelvesView({
    super.key,
    required this.controller,
    required this.onResume,
  });
  final AppController controller;
  final ResumeVideo onResume;
  @override
  State<ShelvesView> createState() => _ShelvesState();
}

class _ShelvesState extends State<ShelvesView> {
  late int selected = widget.controller.continueShelf.isNotEmpty ? 0 : 1;
  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final lists = [c.continueShelf, c.bookmarksShelf, c.historyShelf];
    final list = lists[selected];
    return Column(
      children: [
        SizedBox(
          height: 66,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              for (final (index, label) in [
                'Продолжить',
                'Закладки',
                'История',
              ].indexed)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(label),
                    selected: selected == index,
                    onSelected: (_) => setState(() => selected = index),
                  ),
                ),
            ],
          ),
        ),
        if (list.isEmpty)
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 60, 24, 24),
              child: Column(
                children: [
                  Icon(
                    [
                      Icons.play_circle_outline,
                      Icons.bookmark_border_rounded,
                      Icons.history,
                    ][selected],
                    color: Theme.of(context).colorScheme.primary,
                    size: 50,
                  ),
                  const SizedBox(height: 20),
                  Text(
                    [
                      'Пока нечего продолжить',
                      'Здесь будут ваши закладки',
                      'История пуста',
                    ][selected],
                    style: Theme.of(context).textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    selected == 1
                        ? 'Нажмите на значок закладки на обложке фильма.'
                        : 'Начните просмотр, и фильм появится здесь.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: () => c.setTab(0),
                    child: const Text('В каталог'),
                  ),
                ],
              ),
            ),
          )
        else
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: list.length,
              itemBuilder: (context, index) {
                final p = list[index];
                final entry = c.lookup(p.source, p.id);
                final duration = p.durationMs ?? 0;
                final title =
                    entry?.title ??
                    (p.source == 'direct'
                        ? 'Внешнее видео'
                        : 'Видео недоступно');
                return Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    onTap: () => widget.onResume(p.source, p.id, p.positionMs),
                    leading: SizedBox(
                      width: 78,
                      height: 56,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: entry == null
                            ? const Icon(Icons.video_file_outlined)
                            : Artwork(entry, thumbnail: true),
                      ),
                    ),
                    title: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.positionMs > 0
                              ? [
                                  _fmt(p.positionMs),
                                  if (duration > 0) _fmt(duration),
                                ].join(' / ')
                              : entry?.caption ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (duration > 0)
                          LinearProgressIndicator(
                            value: p.positionMs / duration,
                            minHeight: 3,
                          ),
                      ],
                    ),
                    trailing: selected == 1 && entry != null
                        ? IconButton(
                            tooltip: 'Убрать из закладок',
                            icon: const Icon(Icons.bookmark_rounded),
                            onPressed: () => c.toggleBookmark(entry),
                          )
                        : const Icon(Icons.play_arrow_rounded),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  static String _fmt(int ms) => [
    if (ms >= 3600000) ms ~/ 3600000,
    ms ~/ 60000 % 60,
    ms ~/ 1000 % 60,
  ].map((s) => s.toString().padLeft(2, '0')).join(':');
}
