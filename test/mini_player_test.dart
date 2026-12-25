// The mini player says when a stream is reconnecting.

import 'dart:async';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noir_player/core/state/playback.dart';
import 'package:noir_player/core/theme/app_theme.dart';
import 'package:noir_player/widgets/mini_player.dart';

void main() {
  testWidgets('the artist line gives way while reconnecting', (tester) async {
    final semantics = tester.ensureSemantics();
    final reconnecting = StreamController<bool>();
    addTearDown(reconnecting.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mediaItemProvider.overrideWith(
            (ref) => Stream.value(
              const MediaItem(id: 'stream', title: 'Aashiyan', artist: 'Shreya'),
            ),
          ),
          reconnectingProvider.overrideWith((ref) => reconnecting.stream),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(bottomNavigationBar: MiniPlayer(onTap: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Shreya'), findsOneWidget);
    final size = tester.getSize(find.byType(MiniPlayer));

    reconnecting.add(true);
    await tester.pumpAndSettle();
    expect(find.text('Shreya'), findsNothing);
    expect(
      tester.getSemantics(find.text('Reconnecting…')),
      containsSemantics(label: 'Reconnecting…', isLiveRegion: true),
    );
    expect(tester.getSize(find.byType(MiniPlayer)), size);

    reconnecting.add(false);
    await tester.pumpAndSettle();
    expect(find.text('Shreya'), findsOneWidget);
    expect(find.text('Reconnecting…'), findsNothing);
    semantics.dispose();
  });
}
