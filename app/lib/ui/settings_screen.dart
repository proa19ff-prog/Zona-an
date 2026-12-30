import 'package:flutter/material.dart';

import '../player/playback_profile.dart';
import '../state/app_controller.dart';
import 'theme.dart';

class SettingsView extends StatefulWidget {
  const SettingsView({super.key, required this.controller, this.tv = false});

  final AppController controller;
  final bool tv;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  late final _folderCtrl = TextEditingController();
  late final _langsCtrl = TextEditingController(
    text: widget.controller.preferredLangsRaw,
  );
  late final _studiosCtrl = TextEditingController(
    text: widget.controller.preferredStudiosRaw,
  );
  late final _tmdbCtrl = TextEditingController(
    text: widget.controller.tmdbApiKey,
  );
  late final _whisperCtrl = TextEditingController(
    text: widget.controller.whisperEndpoint,
  );
  late final _davUrlCtrl = TextEditingController(
    text: widget.controller.webdavUrl,
  );
  late final _davUserCtrl = TextEditingController(
    text: widget.controller.webdavUser,
  );
  late final _davPassCtrl = TextEditingController();

  @override
  void dispose() {
    _folderCtrl.dispose();
    _langsCtrl.dispose();
    _studiosCtrl.dispose();
    _tmdbCtrl.dispose();
    _whisperCtrl.dispose();
    _davUrlCtrl.dispose();
    _davUserCtrl.dispose();
    _davPassCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final pad = widget.tv ? 28.0 : 16.0;

    return ListView(
      padding: EdgeInsets.all(pad),
      children: [
        Text('Тема оформления', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final mode in AppThemeMode.values)
              ChoiceChip(
                label: Text(mode.label),
                selected: c.themeMode == mode,
                onSelected: (_) => c.setTheme(mode),
              ),
          ],
        ),
        const SizedBox(height: 20),
        Text(
          'Профиль производительности',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final p in PlaybackProfile.values)
              ChoiceChip(
                label: Text(p.label),
                selected: c.profile == p,
                onSelected: (_) => c.setProfile(p),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(c.profile.subtitle, style: Theme.of(context).textTheme.bodySmall),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Нормализация громкости (dynaudnorm)'),
          subtitle: Text(
            c.profile == PlaybackProfile.potato
                ? 'Принудительно отключена в «Режиме тапка»'
                : 'Выравнивает тихую речь и громкие эффекты',
          ),
          value: c.effectiveNormalizeVolume,
          onChanged: c.profile == PlaybackProfile.potato
              ? null
              : c.setNormalizeVolume,
        ),
        const Divider(height: 28),
        Text(
          'Аудиодорожки и субтитры',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _langsCtrl,
          decoration: const InputDecoration(
            labelText: 'Приоритет языков (через запятую, напр. ru,en)',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _studiosCtrl,
          decoration: const InputDecoration(
            labelText: 'Предпочитаемые студии (через запятую)',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            onPressed: () => c.saveTrackPreferences(
              langs: _langsCtrl.text,
              studios: _studiosCtrl.text,
            ),
            child: const Text('Сохранить приоритет дорожек'),
          ),
        ),
        const Divider(height: 28),
        Text(
          'Локальные папки библиотеки',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _folderCtrl,
                decoration: const InputDecoration(
                  labelText: 'Путь к папке (диск, USB или смонтированный NAS)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () {
                c.addFolder(_folderCtrl.text);
                _folderCtrl.clear();
              },
              child: const Text('Добавить'),
            ),
          ],
        ),
        for (final root in c.libraryRoots)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.folder_outlined),
            title: Text(root),
            trailing: IconButton(
              tooltip: 'Удалить',
              onPressed: () => c.removeFolder(root),
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          ),
        const Divider(height: 28),
        Text(
          'TMDB API (опционально)',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _tmdbCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Ключ TMDB (хранится локально в SQLite)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () => c.saveTmdbKey(_tmdbCtrl.text),
              child: const Text('Сохранить'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          'Whisper (внешний CLI / endpoint, без встроенных моделей)',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _whisperCtrl,
                decoration: const InputDecoration(
                  labelText: 'Команда или HTTPS endpoint',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () => c.saveWhisperEndpoint(_whisperCtrl.text),
              child: const Text('Сохранить'),
            ),
          ],
        ),
        const Divider(height: 28),
        Text(
          'WebDAV-бэкап истории и закладок',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _davUrlCtrl,
          decoration: const InputDecoration(
            labelText: 'WebDAV URL (https://…)',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _davUserCtrl,
                decoration: const InputDecoration(
                  labelText: 'Логин',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _davPassCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Пароль',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            FilledButton(
              onPressed: () => c.runWebDavBackup(
                url: _davUrlCtrl.text,
                user: _davUserCtrl.text,
                password: _davPassCtrl.text,
              ),
              child: const Text('Отправить бэкап'),
            ),
            OutlinedButton(
              onPressed: () => c.runWebDavRestore(
                url: _davUrlCtrl.text,
                user: _davUserCtrl.text,
                password: _davPassCtrl.text,
              ),
              child: const Text('Восстановить'),
            ),
          ],
        ),
        const Divider(height: 28),
        Text(
          'LAN-пульт и дополнительные модули',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.settings_remote_rounded),
          title: Text(
            c.remoteActive
                ? 'Пульт активен: ${c.remoteAddr} (PIN: ${c.remotePin})'
                : 'LAN-пульт выключен',
          ),
          subtitle: const Text(
            'Отделён от Range-прокси, доступ строго по 6-значному PIN',
          ),
          trailing: c.remoteActive
              ? OutlinedButton(
                  onPressed: c.stopRemote,
                  child: const Text('Стоп'),
                )
              : FilledButton(
                  onPressed: () => c.startRemote(bindLan: false),
                  child: const Text('Запустить'),
                ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.sync_rounded),
          title: Text('${c.scrobbler.providerName}: не подключено'),
          subtitle: const Text('Ноль сетевых запросов до явной авторизации'),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.storage_rounded),
          title: Text(
            c.portableMode
                ? 'Режим данных: Portable (./data/)'
                : 'Режим данных: Стандартный',
          ),
          subtitle: Text(c.core?.dataDir ?? 'Ядро не подключено'),
          trailing: OutlinedButton(
            onPressed: c.clearCache,
            child: const Text('Очистить кэш'),
          ),
        ),
      ],
    );
  }
}
