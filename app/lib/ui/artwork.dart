import 'package:flutter/material.dart';

import '../state/app_controller.dart';

class Artwork extends StatelessWidget {
  const Artwork(this.entry, {super.key, this.thumbnail = false});
  final CatalogEntry entry;
  final bool thumbnail;
  @override
  Widget build(BuildContext context) {
    if (entry.source == 'open-demo' &&
        const {'sintel', 'big-buck-bunny'}.contains(entry.id)) {
      return Image.asset(
        'assets/art/${entry.id}.webp',
        fit: BoxFit.cover,
        alignment: const Alignment(0, -.8),
        excludeFromSemantics: true,
        cacheWidth: thumbnail ? 240 : 864,
      );
    }
    const shades = [
      Color(0xff823d39),
      Color(0xff3d6362),
      Color(0xff465373),
      Color(0xff6d4d74),
      Color(0xff73542c),
    ];
    final tone = shades[entry.title.hashCode % shades.length];
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tone, const Color(0xff161821)],
        ),
      ),
      child: Align(
        alignment: const Alignment(0, -.28),
        child: Icon(
          entry.kind == 'series' ? Icons.live_tv_rounded : Icons.movie_outlined,
          size: thumbnail ? 26 : 56,
          color: Colors.white54,
        ),
      ),
    );
  }
}

class BookmarkButton extends StatelessWidget {
  const BookmarkButton(this.entry, this.controller, {super.key});
  final CatalogEntry entry;
  final AppController controller;
  @override
  Widget build(BuildContext context) {
    final saved = controller.isBookmarked(entry);
    return IconButton(
      tooltip: saved ? 'Убрать из закладок' : 'В закладки',
      onPressed: () => controller.toggleBookmark(entry),
      icon: CircleAvatar(
        radius: 19,
        backgroundColor: const Color(0x940B0B0D),
        child: Icon(
          saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
          size: 21,
          color: saved ? const Color(0xffff9562) : Colors.white,
        ),
      ),
    );
  }
}
