import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/youtube_native.dart';
import '../../core/state/library.dart';
import '../../core/state/settings.dart';
import '../../core/state/sleep_timer.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/playback_menus.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);

    final theme = Theme.of(context);

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        toolbarHeight: 68,
        leadingWidth: 72,
        leading: Navigator.of(context).canPop()
            ? Center(
                child: BackButton(
                  style: IconButton.styleFrom(
                    backgroundColor: theme.colorScheme.onSurface.withValues(
                      alpha: 0.08,
                    ),
                    fixedSize: const Size(44, 44),
                  ),
                ),
              )
            : null,
        title: const Text('Settings'),
        titleTextStyle: theme.appBarTheme.titleTextStyle?.copyWith(
          fontSize: 24,
        ),
      ),
      body: Container(
        decoration: AppTheme.topFade(context),
        child: Builder(
          builder: (context) {
            return ListView(
              padding: EdgeInsets.only(
                top: MediaQuery.paddingOf(context).top + 68,
                bottom: MediaQuery.paddingOf(context).bottom + 32,
              ),
              children: [
                RadioGroup<ThemeMode>(
                  groupValue: settings.themeMode,
                  onChanged: (mode) {
                    if (mode != null) notifier.setThemeMode(mode);
                  },
                  child: const _SettingsGroup(
                    title: 'Appearance',
                    dividerIndent: 72,
                    children: [
                      RadioListTile<ThemeMode>(
                        title: Text('System default'),
                        subtitle: Text('Follow the system theme'),
                        value: ThemeMode.system,
                        secondary: Icon(Icons.settings_rounded),
                      ),
                      RadioListTile<ThemeMode>(
                        title: Text('Light'),
                        value: ThemeMode.light,
                        secondary: Icon(Icons.light_mode_outlined),
                      ),
                      RadioListTile<ThemeMode>(
                        title: Text('Dark'),
                        value: ThemeMode.dark,
                        secondary: Icon(Icons.dark_mode_rounded),
                      ),
                    ],
                  ),
                ),

                _SettingsGroup(
                  title: 'Library',
                  children: [
                    ListTile(
                      leading: const Icon(Icons.folder_outlined),
                      title: const Text('Music & download folder'),
                      subtitle: Text(
                        '${settings.musicFolderLabel} • new downloads are saved here',
                      ),
                      trailing: const _Chevron(),
                      onTap: () => _pickMusicFolder(context, ref),
                    ),
                  ],
                ),

                _SettingsGroup(
                  title: 'Playback',
                  children: [
                ListTile(
                  leading: const Icon(Icons.speed_rounded),
                  title: const Text('Playback speed'),
                  subtitle: Text(formatSpeed(settings.playbackSpeed)),
                  trailing: const _Chevron(),
                  onTap: () => showPlaybackSpeedSheet(context),
                ),
                ListTile(
                  leading: const Icon(Icons.av_timer_rounded),
                  title: const Text('Seek interval'),
                  subtitle: Text(
                    '${AppSettings.seekIntervalLabel(settings.seekIntervalSeconds)}'
                    ' • player buttons, notification / lock screen and '
                    'headset seek',
                  ),
                  trailing: const _Chevron(),
                  onTap: () => _pickSeekInterval(context, settings, notifier),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.call_outlined),
                  title: const Text('Resume playback after a call'),
                  subtitle: const Text('Stay paused otherwise'),
                  value: settings.resumeAfterCall,
                  onChanged: notifier.setResumeAfterCall,
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.history),
                  title: const Text('Resume last song on startup'),
                  subtitle: const Text('Reopen where you left off'),
                  value: settings.resumeLastSong,
                  onChanged: notifier.setResumeLastSong,
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.queue_music),
                  title: const Text('Spotify-style queue'),
                  subtitle: const Text(
                    'Play next / Add to queue and an editable queue',
                  ),
                  value: settings.spotifyQueue,
                  onChanged: notifier.setSpotifyQueue,
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.lyrics_outlined),
                  title: const Text('Online lyrics'),
                  subtitle: const Text(
                    "Look up lyrics on LRCLIB and YouTube Music using the "
                    "song's title, artist, album and duration.",
                  ),
                  value: settings.onlineLyrics,
                  onChanged: notifier.setOnlineLyrics,
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.swipe),
                  title: const Text('Stop on application swipe'),
                  subtitle: const Text(
                    'Stop music when the app is swiped away from recents. '
                    'Off: it keeps playing in the notification',
                  ),
                  value: settings.stopOnAppSwipe,
                  onChanged: notifier.setStopOnAppSwipe,
                ),
                  ],
                ),

                _SettingsGroup(
                  title: 'Notification',
                  children: [
                SwitchListTile(
                  secondary: const Icon(Icons.forward_10_rounded),
                  title: const Text('Seek buttons on lock screen'),
                  subtitle: Text(
                    'Back / forward ${settings.seekIntervalSeconds} s buttons '
                    'beside play on the lock screen, the media notification '
                    'and the quick-settings player. Some phones show them '
                    'only when the player is expanded. '
                    'On iPhone they replace previous / next.',
                  ),
                  value: settings.seekButtonsInNotification,
                  onChanged: notifier.setSeekButtonsInNotification,
                ),
                  ],
                ),

                _SettingsGroup(
                  title: 'Timer',
                  children: [
                Consumer(
                  builder: (context, ref, _) {
                    final remaining = ref.watch(sleepTimerProvider);
                    return ListTile(
                      leading: const Icon(Icons.bedtime_outlined),
                      title: const Text('Sleep timer'),
                      subtitle: Text(
                        remaining != null
                            ? 'Stops in ${formatTimerDuration(remaining)}'
                            : 'Disabled',
                      ),
                      trailing: const _Chevron(),
                      onTap: () => showSleepTimerSheet(context),
                    );
                  },
                ),
                  ],
                ),

                _SettingsGroup(
                  title: 'Discover',
                  children: [
                if (YouTubeNative.available)
                  ListTile(
                    leading: const Icon(Icons.phone_android_outlined),
                    title: const Text('Songs come straight from YouTube'),
                    subtitle: Text(
                      'Your phone finds, plays and downloads songs on YouTube '
                      'itself (with ${Platform.isIOS ? 'YouTubeKit' : 'NewPipe Extractor'}), '
                      'with no key or limit. '
                      "The trending list and search come from Last.fm through "
                      "Noir Player's server, or with your own key below."
                      '${Platform.isIOS ? " If YouTube can't be reached that way, the server (or your own keys below) is used instead." : ''}',
                    ),
                  )
                else
                  const ListTile(
                    leading: Icon(Icons.cloud_outlined),
                    title: Text("Runs through Noir Player's server"),
                    subtitle: Text(
                      'Optionally add your own keys below. A service with a '
                      'key is called directly with it.',
                    ),
                  ),
                ListTile(
                  leading: const Icon(Icons.key_outlined),
                  title: const Text('Last.fm API key'),
                  subtitle: Text(_keyStatus(settings.lastFmApiKey)),
                  trailing: const _Chevron(),
                  onTap: () => _editApiKey(
                    context,
                    title: 'Last.fm API key',
                    current: settings.lastFmApiKey,
                    save: notifier.setLastFmApiKey,
                  ),
                ),
                // The phone reaches YouTube itself, without these. iOS still
                // falls back to them.
                if (!YouTubeNative.available || Platform.isIOS) ...[
                  ListTile(
                    leading: const Icon(Icons.key_outlined),
                    title: const Text('YouTube Data API key'),
                    subtitle: Text(_keyStatus(settings.youtubeApiKey)),
                    trailing: const _Chevron(),
                    onTap: () => _editApiKey(
                      context,
                      title: 'YouTube Data API key',
                      current: settings.youtubeApiKey,
                      save: notifier.setYoutubeApiKey,
                    ),
                  ),
                  ListTile(
                    leading: const Icon(Icons.key_outlined),
                    title: const Text('RapidAPI key'),
                    subtitle: Text(_keyStatus(settings.rapidApiKey)),
                    trailing: const _Chevron(),
                    onTap: () => _editApiKey(
                      context,
                      title: 'RapidAPI key',
                      current: settings.rapidApiKey,
                      save: notifier.setRapidApiKey,
                    ),
                  ),
                ],
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _pickMusicFolder(BuildContext context, WidgetRef ref) async {
    // Folders come from the song list the Library already loaded.
    try {
      await ref.read(librarySongsProvider.future);
    } catch (_) {}
    if (!context.mounted) return;
    final sorted = ref.read(songFoldersProvider);

    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (ctx, controller) => ListView(
          controller: controller,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Text(
                'Music folder',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.restore),
              title: const Text('Default (Music folder)'),
              onTap: () => Navigator.pop(ctx, ''),
            ),
            const Divider(height: 1),
            for (final f in sorted)
              ListTile(
                leading: const Icon(Icons.folder),
                title: Text(
                  f.split('/').lastWhere((p) => p.isNotEmpty, orElse: () => f),
                ),
                subtitle: Text(f, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.pop(ctx, f),
              ),
          ],
        ),
      ),
    );
    if (selected == null) return;
    await ref
        .read(settingsProvider.notifier)
        .setMusicFolderPath(selected.isEmpty ? null : selected);
  }

  String _keyStatus(String key) => key.isEmpty
      ? "Not set • uses Noir Player's server"
      : 'Your key • called directly';

  Future<void> _editApiKey(
    BuildContext context, {
    required String title,
    required String current,
    required Future<void> Function(String key) save,
  }) async {
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => _ApiKeyDialog(title: title, initialValue: current),
    );
    if (value != null) await save(value);
  }

  Future<void> _pickSeekInterval(
    BuildContext context,
    AppSettings settings,
    SettingsNotifier notifier,
  ) async {
    // Popped by the "Custom…" entry.
    const custom = -1;
    final current = settings.seekIntervalSeconds;
    final isPreset = AppSettings.seekIntervalPresets.contains(current);

    final selected = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Seek interval'),
        children: [
          RadioGroup<int>(
            groupValue: current,
            onChanged: (value) => Navigator.pop(context, value),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final seconds in AppSettings.seekIntervalPresets)
                  RadioListTile<int>(
                    title: Text('$seconds seconds'),
                    value: seconds,
                  ),
              ],
            ),
          ),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            leading: Icon(isPreset ? Icons.edit_outlined : Icons.check),
            title: const Text('Custom…'),
            subtitle: isPreset
                ? null
                : Text(AppSettings.seekIntervalLabel(current)),
            onTap: () => Navigator.pop(context, custom),
          ),
        ],
      ),
    );
    if (selected == null) return;
    if (selected != custom) {
      await notifier.setSeekIntervalSeconds(selected);
      return;
    }

    if (!context.mounted) return;
    final seconds = await showDialog<int>(
      context: context,
      builder: (context) => _SeekIntervalDialog(initialSeconds: current),
    );
    if (seconds != null) await notifier.setSeekIntervalSeconds(seconds);
  }
}

/// Asks for a custom seek interval (whole seconds within the allowed range).
/// Pops with the seconds, or null on cancel.
class _SeekIntervalDialog extends StatefulWidget {
  const _SeekIntervalDialog({required this.initialSeconds});

  final int initialSeconds;

  @override
  State<_SeekIntervalDialog> createState() => _SeekIntervalDialogState();
}

class _SeekIntervalDialogState extends State<_SeekIntervalDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: '${widget.initialSeconds}',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final seconds = AppSettings.parseSeekInterval(_controller.text);
    if (seconds != null) Navigator.pop(context, seconds);
  }

  @override
  Widget build(BuildContext context) {
    const min = AppSettings.minSeekIntervalSeconds;
    const max = AppSettings.maxSeekIntervalSeconds;
    final text = _controller.text;
    final valid = AppSettings.parseSeekInterval(text) != null;

    return AlertDialog(
      title: const Text('Custom seek interval'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(3),
        ],
        decoration: InputDecoration(
          suffixText: 'seconds',
          helperText: '$min–$max seconds',
          errorText: text.isEmpty || valid
              ? null
              : 'Enter a number from $min to $max',
        ),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: valid ? _submit : null,
          child: const Text('OK'),
        ),
      ],
    );
  }
}

/// A titled, rounded card of settings rows with thin dividers between them.
class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({
    required this.title,
    required this.children,
    this.dividerIndent = 68,
  });

  final String title;
  final List<Widget> children;
  final double dividerIndent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 20, 4, 10),
            child: Text(
              title.toUpperCase(),
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.2,
                color: scheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
          Material(
            color: dark
                ? Colors.white.withValues(alpha: 0.045)
                : scheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(
                color: scheme.onSurface.withValues(alpha: dark ? 0.07 : 0.08),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: ListTileTheme.merge(
              shape: const RoundedRectangleBorder(),
              contentPadding: const EdgeInsets.symmetric(horizontal: 18),
              minVerticalPadding: 14,
              horizontalTitleGap: 18,
              iconColor: scheme.onSurface.withValues(alpha: 0.9),
              titleTextStyle: theme.textTheme.titleMedium?.copyWith(
                fontSize: 16.5,
                fontWeight: FontWeight.w600,
              ),
              subtitleTextStyle: theme.textTheme.bodyMedium?.copyWith(
                fontSize: 13.5,
                height: 1.3,
                color: scheme.onSurface.withValues(alpha: 0.6),
              ),
              child: Column(
                children: [
                  for (var i = 0; i < children.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        thickness: 1,
                        indent: dividerIndent,
                        endIndent: 18,
                        color: scheme.onSurface.withValues(alpha: 0.07),
                      ),
                    children[i],
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The ">" at the end of a row that opens a picker.
class _Chevron extends StatelessWidget {
  const _Chevron();

  @override
  Widget build(BuildContext context) => Icon(
    Icons.chevron_right_rounded,
    color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.45),
  );
}

/// Edits one service key. The key is hidden unless the user chooses to show
/// it. Pops with the entered text, '' to clear, or null on cancel.
class _ApiKeyDialog extends StatefulWidget {
  const _ApiKeyDialog({required this.title, required this.initialValue});

  final String title;
  final String initialValue;

  @override
  State<_ApiKeyDialog> createState() => _ApiKeyDialogState();
}

class _ApiKeyDialogState extends State<_ApiKeyDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );
  bool _obscured = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        obscureText: _obscured,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          hintText: 'Paste your key',
          helperText: "Leave empty to use Noir Player's server",
          helperMaxLines: 2,
          suffixIcon: IconButton(
            tooltip: _obscured ? 'Show key' : 'Hide key',
            icon: Icon(_obscured ? Icons.visibility : Icons.visibility_off),
            onPressed: () => setState(() => _obscured = !_obscured),
          ),
        ),
        onSubmitted: (value) => Navigator.pop(context, value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, ''),
          child: const Text('Clear'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
