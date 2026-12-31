import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zonan/core/core_bridge.dart';
import 'package:zonan/mobile/mobile_shell.dart';
import 'package:zonan/state/app_controller.dart';
import 'package:zonan/ui/theme.dart';
import 'package:zonan/ui/catalog_views.dart';
import 'package:zonan/ui/title_card_screen.dart';

const movie = CatalogEntry(
  source: 'open-demo',
  id: 'sintel',
  title: 'Sintel',
  kind: 'movie',
  year: 2010,
  genres: ['animation', 'fantasy'],
  quality: '720p',
  qualities: ['720p'],
);
const other = CatalogEntry(
  source: 'open-demo',
  id: 'big-buck-bunny',
  title: 'Big Buck Bunny',
  kind: 'movie',
  year: 2008,
  genres: ['animation', 'comedy'],
  quality: '360p',
  qualities: ['360p', '180p'],
);

void main() {
  test('Lower alternate quality and shelves survive active search', () {
    final c = AppController()..demoItems = [movie, other];
    c.applyFilters('180p', false);
    expect(c.allCatalogItems, [other]);
    c.setSearch('non-existing');
    expect(c.allCatalogItems, isEmpty);
    expect(c.lookup('open-demo', 'sintel'), movie);
    c.dispose();
  });
  for (final size in [
    const Size(320, 600),
    const Size(412, 915),
    const Size(800, 360),
  ]) {
    testWidgets(
      'Real catalog, filters, settings and direct playback at $size',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final c = AppController()..demoItems = [other, movie];
        String? played;
        await tester.pumpWidget(
          ListenableBuilder(
            listenable: c,
            builder: (context, _) => MaterialApp(
              theme: buildZonanTheme(c.themeMode),
              home: MobileShell(
                controller: c,
                onOpenEntry: (_) {},
                onOpenDirectPath: (_) {},
                onResume: (_, id, _) => played = id,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Баланс'), findsNothing);
        final toggle = find.byTooltip('Компактная сетка');
        expect(
          tester.getCenter(toggle).dx,
          lessThan(
            tester.getCenter(find.byTooltip('Открыть файл или ссылку')).dx,
          ),
        );
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(c.compactCatalog, isTrue);
        expect(
          tester.getTopLeft(find.text('Sintel')).dy,
          tester.getTopLeft(find.text('Big Buck Bunny')).dy,
        );
        await tester.tap(find.byTooltip('Крупные обложки'));
        await tester.pumpAndSettle();
        expect(c.compactCatalog, isFalse);
        if (size.width < 580) {
          expect(
            tester.getTopLeft(find.text('Sintel')).dy,
            lessThan(tester.getTopLeft(find.text('Big Buck Bunny')).dy),
          );
        }
        await tester.tap(find.byTooltip('Смотреть Sintel'));
        expect(played, 'sintel');
        await tester.tap(find.byTooltip('Фильтры'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('180p'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Применить'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Применить'));
        await tester.pumpAndSettle();
        expect(find.text('Sintel'), findsNothing);
        expect(find.text('Big Buck Bunny'), findsOneWidget);
        await tester.tap(find.byTooltip('Компактная сетка'));
        await tester.pumpAndSettle();
        expect(c.qualityFilter, '180p');
        expect(find.text('Sintel'), findsNothing);
        expect(find.byTooltip('Крупные обложки'), findsOneWidget);
        await tester.tap(find.byTooltip('Поиск'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextFormField), 'Nothing');
        await tester.pumpAndSettle();
        expect(find.text('Ничего не найдено'), findsOneWidget);
        await tester.tap(find.text('Настройки'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Воспроизведение'));
        await tester.pumpAndSettle();
        expect(find.text('Профиль производительности'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'Local collection uses two columns and keeps offscreen items lazy',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 680));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final c = AppController()
        ..localMovies = List.generate(
          40,
          (i) => CatalogEntry(
            source: 'local-library',
            kind: 'movie',
            id: '$i',
            title: 'Фильм $i',
            year: 2020,
            quality: '1080p',
          ),
        );
      String? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CatalogGridView(
              controller: c,
              onOpenEntry: (e) => opened = e.id,
              onResume: (_, _, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Фильм 0')).dy,
        tester.getTopLeft(find.text('Фильм 1')).dy,
      );
      expect(find.text('Фильм 39'), findsNothing);
      await tester.tap(find.text('Фильм 1'));
      expect(opened, '1');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('Details update when a bookmark changes', (tester) async {
    final c = AppController();
    await tester.pumpWidget(
      MaterialApp(
        home: TitleCardScreen(
          controller: c,
          entry: movie,
          streams: const [
            {'quality': '720p', 'extension': 'mkv'},
          ],
          onPlayStream: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('В закладки'), findsOneWidget);
    expect(find.textContaining('Смотреть'), findsOneWidget);
    c.bookmarksShelf = const [
      PlaybackProgress(
        source: 'open-demo',
        id: 'sintel',
        positionMs: 0,
        bookmarked: true,
      ),
    ];
    c.setStatus('saved');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Убрать из закладок'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
