import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/app_controller.dart';

class TitleCardScreen extends StatelessWidget {
  const TitleCardScreen({
    super.key,
    required this.entry,
    required this.controller,
    required this.streams,
    required this.onPlayStream,
    this.tv = false,
  });

  final CatalogEntry entry;
  final AppController controller;
  final List<Map<String, Object?>> streams;
  final ValueChanged<Map<String, Object?>> onPlayStream;
  final bool tv;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bookmarked = controller.isBookmarked(entry);

    return Scaffold(
      appBar: AppBar(
        title: Text(entry.title),
        actions: [
          IconButton(
            tooltip: bookmarked ? 'Убрать из закладок' : 'В закладки',
            onPressed: () => controller.toggleBookmark(entry),
            icon: Icon(
              bookmarked
                  ? Icons.bookmark_rounded
                  : Icons.bookmark_border_rounded,
              color: bookmarked ? scheme.primary : null,
            ),
          ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.all(tv ? 36 : 20),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: tv ? 160 : 112,
                height: tv ? 224 : 160,
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Theme.of(context).dividerColor),
                ),
                child: Icon(
                  Icons.movie_creation_outlined,
                  size: tv ? 56 : 40,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    if (entry.badgeLine.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        entry.badgeLine,
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(color: scheme.primary),
                      ),
                    ],
                    if (entry.description.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(entry.description),
                    ],
                    if (entry.attribution != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        entry.attribution!,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        if (streams.isNotEmpty)
                          FilledButton.icon(
                            onPressed: () => onPlayStream(streams.first),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: const Text('Смотреть'),
                          ),
                        if (entry.officialUrl != null)
                          OutlinedButton.icon(
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(text: entry.officialUrl!),
                              );
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Официальная ссылка скопирована',
                                    ),
                                  ),
                                );
                              }
                            },
                            icon: const Icon(Icons.open_in_new_rounded),
                            label: const Text('Открыть официально'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text(
            'Доступные потоки',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 10),
          if (streams.isEmpty)
            const Text('Потоки отсутствуют')
          else
            for (final s in streams)
              Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  leading: Icon(
                    Icons.high_quality_rounded,
                    color: scheme.primary,
                  ),
                  title: Text(
                    '${s['quality'] ?? 'unknown'} · ${(s['extension'] ?? '').toString().toUpperCase()}',
                  ),
                  subtitle: Text(
                    'Источник: ${s['kind'] ?? ''}'
                    '${s['codec'] != null ? ' · ${s['codec']}' : ''}'
                    '${s['size_bytes'] is num ? ' · ${(((s['size_bytes'] as num) / (1024 * 1024))).toStringAsFixed(1)} МиБ' : ''}',
                  ),
                  trailing: FilledButton(
                    onPressed: () => onPlayStream(s),
                    child: const Text('Запустить'),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
