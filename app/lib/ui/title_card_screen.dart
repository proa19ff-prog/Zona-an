import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/app_controller.dart';
import 'artwork.dart';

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
    final theme = Theme.of(context);
    final resume = controller.continueShelf.any(
      (p) => p.source == entry.source && p.id == entry.id,
    );
    final preferred =
        streams
            .where((s) => s['quality'] == controller.qualityFilter)
            .firstOrNull ??
        streams.firstOrNull;
    final pad = tv ? 46.0 : 20.0;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.only(bottom: pad),
          children: [
            SizedBox(
              height: (MediaQuery.sizeOf(context).width * .88).clamp(
                265.0,
                430.0,
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Artwork(entry),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black26,
                          Colors.transparent,
                          theme.scaffoldBackgroundColor,
                        ],
                        stops: const [0, .5, 1],
                      ),
                    ),
                  ),
                  Positioned(
                    top: 8,
                    left: 10,
                    child: IconButton(
                      tooltip: 'Назад',
                      onPressed: () => Navigator.maybePop(context),
                      icon: const CircleAvatar(
                        radius: 19,
                        backgroundColor: Color(0x940B0B0D),
                        child: Icon(
                          Icons.arrow_back_rounded,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 8,
                    right: 10,
                    child: ListenableBuilder(
                      listenable: controller,
                      builder: (_, _) => BookmarkButton(entry, controller),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: pad),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    entry.title,
                    style: TextStyle(
                      fontSize: tv ? 42 : 34,
                      letterSpacing: -.9,
                      fontWeight: FontWeight.w900,
                      height: 1.04,
                    ),
                  ),
                  if (entry.caption.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      entry.caption,
                      style: TextStyle(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: .75,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  if (preferred != null)
                    FilledButton.icon(
                      autofocus: tv,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 54),
                      ),
                      onPressed: () => onPlayStream(preferred),
                      icon: const Icon(Icons.play_arrow_rounded, size: 28),
                      label: Text(
                        [
                          resume ? 'Продолжить' : 'Смотреть',
                          if (preferred['quality'] != null &&
                              preferred['quality'] != 'unknown')
                            preferred['quality'],
                        ].join('   ·   '),
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    )
                  else
                    const Text('Видео недоступно'),
                  if (entry.description.isNotEmpty) ...[
                    const SizedBox(height: 22),
                    Text(
                      entry.description,
                      style: const TextStyle(fontSize: 16, height: 1.46),
                    ),
                  ],
                  if (streams.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    Text(
                      'Варианты просмотра',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    for (final stream in streams)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.play_circle_outline_rounded),
                        title: Text(
                          [
                            if (stream['quality'] != null &&
                                stream['quality'] != 'unknown')
                              stream['quality'],
                            (stream['extension'] ?? 'Видео')
                                .toString()
                                .toUpperCase(),
                            if (stream['codec'] != null &&
                                stream['codec'] != 'unknown')
                              stream['codec'],
                          ].join('  ·  '),
                        ),
                        trailing: stream['size_bytes'] is num
                            ? Text(
                                '${((stream['size_bytes'] as num) / 1048576).toStringAsFixed(1)} МиБ',
                              )
                            : null,
                        onTap: () => onPlayStream(stream),
                      ),
                  ],
                  const Divider(height: 28),
                  if (entry.attribution != null)
                    Text(
                      [entry.attribution, ?entry.license].join('  ·  '),
                      style: theme.textTheme.bodySmall,
                    ),
                  if (entry.officialUrl != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: entry.officialUrl!),
                          );
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Ссылка скопирована'),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.link_rounded),
                        label: const Text('Скопировать ссылку на сайт фильма'),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
