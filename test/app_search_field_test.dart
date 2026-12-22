// The search bar shared by Discover and the Library.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noir_player/core/theme/app_theme.dart';
import 'package:noir_player/widgets/app_search_field.dart';

void main() {
  Future<void> pumpField(
    WidgetTester tester,
    TextEditingController controller, {
    double textScale = 1,
    VoidCallback? onClear,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 328,
              child: AppSearchField(
                controller: controller,
                hintText: 'Search songs or artists',
                onClear: onClear,
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('is at least 56 dp tall', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await pumpField(tester, controller);

    expect(
      tester.getSize(find.byType(AppSearchField)).height,
      greaterThanOrEqualTo(56),
    );
  });

  testWidgets('grows without overflowing at 2x text scale', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await pumpField(tester, controller, textScale: 2);
    await tester.enterText(find.byType(TextField), 'a long search for a song');
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final field = tester.getRect(find.byType(AppSearchField));
    final text = tester.getRect(find.byType(EditableText));
    expect(field.height, greaterThan(56));
    expect(text.top, greaterThanOrEqualTo(field.top));
    expect(text.bottom, lessThanOrEqualTo(field.bottom));
  });

  testWidgets('focus turns the border primary without a height change', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await pumpField(tester, controller);
    final height = tester.getSize(find.byType(AppSearchField)).height;

    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();

    final decorator = tester.widget<InputDecorator>(
      find.byType(InputDecorator),
    );
    expect(decorator.isFocused, isTrue);
    expect(
      decorator.decoration.focusedBorder!.borderSide.color,
      AppTheme.darkTheme.colorScheme.primary,
    );
    expect(tester.getSize(find.byType(AppSearchField)).height, height);
  });

  testWidgets('clear empties the field and tells the screen', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    var cleared = 0;
    await pumpField(tester, controller, onClear: () => cleared++);
    expect(find.byTooltip('Clear search'), findsNothing);

    await tester.enterText(find.byType(TextField), 'kesariya');
    await tester.pump();
    final clear = find.byTooltip('Clear search');
    final target = tester.getSize(find.widgetWithIcon(IconButton, Icons.close_rounded));
    expect(target.width, greaterThanOrEqualTo(48));
    expect(target.height, greaterThanOrEqualTo(48));

    await tester.tap(clear);
    await tester.pump();
    expect(controller.text, isEmpty);
    expect(cleared, 1);
    expect(clear, findsNothing);
  });
}
