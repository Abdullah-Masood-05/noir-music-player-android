import 'dart:async';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/lyrics/lyrics_model.dart';
import '../core/lyrics/lyrics_service.dart' show LyricsSearchException;
import '../core/state/lyrics.dart';
import '../core/state/settings.dart';

/// How long auto-scroll stays out of the way after the user scrolls by hand.
const Duration _manualScrollPause = Duration(seconds: 4);

/// How far one press of a timing button moves the lyrics.
const int _offsetStepMs = 500;

/// Where the current line sits in the panel: this far down, from the top.
const double _followAlignment = 0.33;

/// The lyrics, in place of the artwork on the player screen. A compact title
/// and artist header keeps the song identifiable; the seek bar and transport
/// controls stay where they are.
class LyricsPanel extends StatelessWidget {
  const LyricsPanel({super.key, required this.mediaItem});

  final MediaItem mediaItem;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _PanelHeader(mediaItem: mediaItem),
        const Expanded(child: _PanelBody()),
        const _SourceFooter(),
      ],
    );
  }
}

class _PanelHeader extends StatelessWidget {
  const _PanelHeader({required this.mediaItem});

  final MediaItem mediaItem;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  mediaItem.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  mediaItem.artist ?? 'Unknown Artist',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Lyrics options',
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => _showOptionsSheet(context),
          ),
        ],
      ),
    );
  }
}

class _PanelBody extends ConsumerWidget {
  const _PanelBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(lyricsControllerProvider);
    final lyrics = state.lyrics;
    final Widget child;
    switch (state.status) {
      case LyricsStatus.idle:
      case LyricsStatus.loading:
        child = const _Message(
          key: ValueKey('loading'),
          loading: true,
          title: 'Searching for lyrics…',
        );
      case LyricsStatus.instrumental:
        child = const _Message(
          key: ValueKey('instrumental'),
          icon: Icons.piano_rounded,
          title: 'Instrumental',
          detail: 'This song has no words.',
        );
      case LyricsStatus.notFound:
        child = const _NotFound(key: ValueKey('not-found'));
      case LyricsStatus.unavailable:
        child = _Message(
          key: const ValueKey('unavailable'),
          icon: Icons.cloud_off_rounded,
          title: "Couldn't reach lyrics services",
          detail: 'Check your connection and try again.',
          actionLabel: 'Try again',
          onAction: () =>
              ref.read(lyricsControllerProvider.notifier).retry(),
        );
      case LyricsStatus.ready:
        child = lyrics == null
            ? const SizedBox.shrink()
            : lyrics.synced
            ? _SyncedLyrics(key: ObjectKey(lyrics), lyrics: lyrics)
            : _PlainLyrics(key: ObjectKey(lyrics), lyrics: lyrics);
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      layoutBuilder: (current, previous) => Stack(
        fit: StackFit.expand,
        children: [...previous, if (current != null) current],
      ),
      child: child,
    );
  }
}

class _NotFound extends ConsumerWidget {
  const _NotFound({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = ref.watch(settingsProvider.select((s) => s.onlineLyrics));
    return _Message(
      icon: Icons.lyrics_outlined,
      title: 'No lyrics found',
      detail: online
          ? 'Nothing on LRCLIB or YouTube Music matches this song.'
          : 'Online lyrics are off. Turn them on in Settings, or search '
                'yourself.',
      actionLabel: 'Search again',
      onAction: () => _showSearchSheet(context),
    );
  }
}

/// A centred note: a spinner or an icon, a title, a muted detail and maybe a
/// button.
class _Message extends StatelessWidget {
  const _Message({
    super.key,
    this.icon,
    this.loading = false,
    required this.title,
    this.detail,
    this.actionLabel,
    this.onAction,
  });

  final IconData? icon;
  final bool loading;
  final String title;
  final String? detail;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (loading)
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
            else if (icon != null)
              Icon(icon, size: 40, color: muted),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            if (detail != null) ...[
              const SizedBox(height: 6),
              Text(
                detail!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ],
            if (actionLabel != null) ...[
              const SizedBox(height: 16),
              FilledButton.tonal(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

/// "LRCLIB", "YouTube Music · Musixmatch", "Embedded" or "Local .lrc".
class _SourceFooter extends ConsumerWidget {
  const _SourceFooter();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref.watch(
      lyricsControllerProvider.select((s) => s.lyrics?.attribution),
    );
    if (text == null) return const SizedBox(height: 8);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
        ),
      ),
    );
  }
}

/// Fades the top and bottom edges of [child] out.
class _EdgeFade extends StatelessWidget {
  const _EdgeFade({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.transparent,
          Colors.black,
          Colors.black,
          Colors.transparent,
        ],
        stops: [0.0, 0.08, 0.9, 1.0],
      ).createShader(bounds),
      child: child,
    );
  }
}

class _PlainLyrics extends StatelessWidget {
  const _PlainLyrics({super.key, required this.lyrics});

  final Lyrics lyrics;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _EdgeFade(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
        child: SelectableText(
          lyrics.lines.map((line) => line.text).join('\n'),
          style: theme.textTheme.titleMedium?.copyWith(
            height: 1.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// Synced lyrics: the current line is large and in the accent colour, past
/// lines are dimmer than upcoming ones, and the list glides so that the
/// current line sits about a third of the way down. Scrolling by hand pauses
/// that for a few seconds; tapping a line seeks to it.
///
/// Only the current line index is watched (through `select`), so the position
/// ticks of the player never rebuild this screen, and each line rebuilds only
/// when it becomes, or stops being, the current one.
class _SyncedLyrics extends ConsumerStatefulWidget {
  const _SyncedLyrics({super.key, required this.lyrics});

  final Lyrics lyrics;

  @override
  ConsumerState<_SyncedLyrics> createState() => _SyncedLyricsState();
}

class _SyncedLyricsState extends ConsumerState<_SyncedLyrics> {
  final ScrollController _scroll = ScrollController();
  late final List<GlobalKey> _keys = List.generate(
    widget.lyrics.lines.length,
    (_) => GlobalKey(),
  );
  Timer? _resume;
  bool _userScrolling = false;
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    // Open at the current line, without gliding there.
    WidgetsBinding.instance.addPostFrameCallback((_) => _follow(jump: true));
  }

  @override
  void dispose() {
    _resume?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// Brings the current line to the one-third mark.
  void _follow({bool jump = false}) {
    if (!mounted || _paused || _userScrolling || !_scroll.hasClients) return;
    final index = ref.read(lyricsCurrentLineProvider);
    final duration = jump
        ? Duration.zero
        : (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
        ? Duration.zero
        : const Duration(milliseconds: 520);
    if (index == null) {
      // Before the first line: back to the top.
      if (_scroll.offset > 0) {
        if (duration == Duration.zero) {
          _scroll.jumpTo(0);
        } else {
          _scroll.animateTo(0, duration: duration, curve: Curves.easeOutCubic);
        }
      }
      return;
    }
    if (index >= _keys.length) return;
    final target = _keys[index].currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      alignment: _followAlignment,
      duration: duration,
      curve: Curves.easeOutCubic,
      alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
    );
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      // The user took the scroll.
      _userScrolling = true;
      _resume?.cancel();
    } else if (notification is ScrollEndNotification && _userScrolling) {
      _userScrolling = false;
      _pauseFollowing();
    }
    return false;
  }

  void _pauseFollowing() {
    _paused = true;
    _resume?.cancel();
    _resume = Timer(_manualScrollPause, () {
      _paused = false;
      _follow();
    });
  }

  void _seekTo(int index) {
    ref.read(lyricsControllerProvider.notifier).seekToLine(index);
    // The tap is the user's choice of where to look: follow again at once.
    _resume?.cancel();
    _paused = false;
    _follow();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int?>(lyricsCurrentLineProvider, (_, _) => _follow());
    final lines = widget.lyrics.lines;
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        return _EdgeFade(
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: SingleChildScrollView(
              controller: _scroll,
              // Room above and below, so the first and last lines can reach
              // the one-third mark.
              padding: EdgeInsets.fromLTRB(24, height * 0.3, 24, height * 0.65),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < lines.length; i++)
                    _LyricLineView(
                      key: _keys[i],
                      index: i,
                      text: lines[i].text,
                      onTap: () => _seekTo(i),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

enum _LineRole { past, current, upcoming }

class _LyricLineView extends ConsumerWidget {
  const _LyricLineView({
    super.key,
    required this.index,
    required this.text,
    required this.onTap,
  });

  final int index;
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(
      lyricsCurrentLineProvider.select(
        (current) => current == null
            ? _LineRole.upcoming
            : index == current
            ? _LineRole.current
            : index < current
            ? _LineRole.past
            : _LineRole.upcoming,
      ),
    );
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    final style = switch (role) {
      _LineRole.current => TextStyle(
        fontSize: 27,
        fontWeight: FontWeight.w800,
        height: 1.25,
        color: theme.colorScheme.primary,
      ),
      _LineRole.past => TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w600,
        height: 1.25,
        color: onSurface.withValues(alpha: 0.28),
      ),
      _LineRole.upcoming => TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w600,
        height: 1.25,
        color: onSurface.withValues(alpha: 0.6),
      ),
    };
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        child: AnimatedDefaultTextStyle(
          style: style,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          child: Text(text.isEmpty ? '♪' : text),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Options: timing, "Search again", "Use automatic"

Future<void> _showOptionsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => _OptionsSheet(
      onSearch: () {
        Navigator.pop(sheetContext);
        if (context.mounted) _showSearchSheet(context);
      },
    ),
  );
}

String _formatOffset(int offsetMs) {
  if (offsetMs == 0) return '0.0s';
  final sign = offsetMs > 0 ? '+' : '-';
  return '$sign${(offsetMs.abs() / 1000).toStringAsFixed(1)}s';
}

class _OptionsSheet extends ConsumerWidget {
  const _OptionsSheet({required this.onSearch});

  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final controller = ref.read(lyricsControllerProvider.notifier);
    final synced = ref.watch(
      lyricsControllerProvider.select((s) => s.lyrics?.synced ?? false),
    );
    final offset = ref.watch(lyricsControllerProvider.select((s) => s.offsetMs));
    final hasSong = ref.watch(
      lyricsControllerProvider.select((s) => s.query != null),
    );
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (synced)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text('Timing', style: theme.textTheme.titleMedium),
                  ),
                  IconButton(
                    tooltip: 'Show lyrics later',
                    onPressed: () => controller.nudgeOffset(-_offsetStepMs),
                    icon: const Icon(Icons.remove_circle_outline_rounded),
                  ),
                  TextButton(
                    onPressed: offset == 0 ? null : () => controller.setOffset(0),
                    child: Text(_formatOffset(offset)),
                  ),
                  IconButton(
                    tooltip: 'Show lyrics sooner',
                    onPressed: () => controller.nudgeOffset(_offsetStepMs),
                    icon: const Icon(Icons.add_circle_outline_rounded),
                  ),
                ],
              ),
            ),
          ListTile(
            leading: const Icon(Icons.search_rounded),
            title: const Text('Search again'),
            enabled: hasSong,
            onTap: onSearch,
          ),
          ListTile(
            leading: const Icon(Icons.restart_alt_rounded),
            title: const Text('Use automatic'),
            subtitle: const Text('Forget my choice and look the song up again'),
            enabled: hasSong,
            onTap: () {
              Navigator.pop(context);
              controller.retry(forget: true);
            },
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Search again

Future<void> _showSearchSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const _SearchSheet(),
  );
}

enum _SearchPhase { idle, searching, results, empty, failed }

class _SearchSheet extends ConsumerStatefulWidget {
  const _SearchSheet();

  @override
  ConsumerState<_SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends ConsumerState<_SearchSheet> {
  final TextEditingController _text = TextEditingController();
  int _request = 0;
  _SearchPhase _phase = _SearchPhase.idle;
  List<LyricsCandidate> _results = const [];

  @override
  void initState() {
    super.initState();
    _text.text =
        ref.read(lyricsControllerProvider).query?.suggestedSearch ?? '';
    // Runs at once with the cleaned "Artist - Title".
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_search());
    });
  }

  @override
  void dispose() {
    _request++;
    _text.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final request = ++_request;
    final text = _text.text.trim();
    if (text.isEmpty) {
      setState(() => _phase = _SearchPhase.idle);
      return;
    }
    setState(() => _phase = _SearchPhase.searching);
    try {
      final list = await ref.read(lyricsServiceProvider).search(text);
      if (!mounted || request != _request) return;
      setState(() {
        _results = list;
        _phase = list.isEmpty ? _SearchPhase.empty : _SearchPhase.results;
      });
    } on LyricsSearchException {
      if (!mounted || request != _request) return;
      setState(() => _phase = _SearchPhase.failed);
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() => _phase = _SearchPhase.failed);
    }
  }

  void _choose(LyricsCandidate candidate) {
    unawaited(
      ref.read(lyricsControllerProvider.notifier).chooseCandidate(candidate),
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final controller = ref.read(lyricsControllerProvider.notifier);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final Widget results;
    switch (_phase) {
      case _SearchPhase.idle:
        results = _hint('Type artist - title, then search.', muted);
      case _SearchPhase.searching:
        results = const Center(child: CircularProgressIndicator());
      case _SearchPhase.empty:
        results = _hint('No matches. Try fewer words.', muted);
      case _SearchPhase.failed:
        results = _hint("Couldn't reach LRCLIB. Check your connection.", muted);
      case _SearchPhase.results:
        results = ListView.builder(
          itemCount: _results.length,
          itemBuilder: (context, i) => _CandidateTile(
            candidate: _results[i],
            onTap: () => _choose(_results[i]),
          ),
        );
    }
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: TextField(
                controller: _text,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(
                  labelText: 'Artist - Title',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: IconButton(
                    tooltip: 'Search',
                    icon: const Icon(Icons.arrow_forward_rounded),
                    onPressed: _search,
                  ),
                ),
              ),
            ),
            Expanded(child: results),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: () {
                      unawaited(controller.markNoLyrics());
                      Navigator.pop(context);
                    },
                    child: const Text('No lyrics for this song'),
                  ),
                  TextButton(
                    onPressed: () {
                      controller.retry(forget: true);
                      Navigator.pop(context);
                    },
                    child: const Text('Use automatic'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _hint(String text, Color color) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(color: color),
      ),
    ),
  );
}

class _CandidateTile extends StatelessWidget {
  const _CandidateTile({required this.candidate, required this.onTap});

  final LyricsCandidate candidate;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final synced = candidate.badge == 'Synced';
    final length = candidate.duration;
    final detail = length == null
        ? candidate.artist
        : '${candidate.artist} · ${_formatLength(length)}';
    return ListTile(
      title: Text(candidate.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: synced
              ? theme.colorScheme.primary.withValues(alpha: 0.16)
              : theme.colorScheme.onSurface.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          candidate.badge,
          style: theme.textTheme.labelSmall?.copyWith(
            fontWeight: FontWeight.w700,
            color: synced
                ? theme.colorScheme.primary
                : theme.colorScheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
      ),
      onTap: onTap,
    );
  }

  static String _formatLength(Duration duration) {
    final seconds = duration.inSeconds;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }
}
