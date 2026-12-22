import 'package:flutter/material.dart';

/// The search bar shared by Discover and the Library: a flat, translucent field
/// shaped like the Settings cards, at least 56 dp tall, that grows with large
/// system text.
class AppSearchField extends StatelessWidget {
  const AppSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.textInputAction,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// Called after the clear button has emptied [controller].
  final VoidCallback? onClear;
  final TextInputAction? textInputAction;

  static const double minHeight = 56;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    // Translucent in dark, so the header fade shows through.
    final fill = dark ? Colors.white.withValues(alpha: 0.07) : scheme.surface;
    final muted = scheme.onSurface.withValues(alpha: 0.7);
    final rest = OutlineInputBorder(
      borderRadius: const BorderRadius.all(Radius.circular(18)),
      borderSide: BorderSide(
        color: scheme.onSurface.withValues(alpha: dark ? 0.07 : 0.10),
      ),
    );

    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) => TextField(
        controller: controller,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        textInputAction: textInputAction,
        onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        cursorColor: scheme.primary,
        textAlignVertical: TextAlignVertical.center,
        style: TextStyle(fontSize: 16, color: scheme.onSurface),
        decoration: InputDecoration(
          hintText: hintText,
          hintMaxLines: 1,
          hintStyle: TextStyle(
            fontSize: 16,
            color: scheme.onSurface.withValues(alpha: 0.6),
          ),
          filled: true,
          fillColor: fill,
          constraints: const BoxConstraints(minHeight: minHeight),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 16,
          ),
          // Starts where the content of a Settings card does.
          prefixIcon: const Padding(
            padding: EdgeInsetsDirectional.only(start: 18, end: 12),
            child: Icon(Icons.search_rounded, size: 24),
          ),
          prefixIconColor: WidgetStateColor.resolveWith(
            (states) =>
                states.contains(WidgetState.focused) ? scheme.primary : muted,
          ),
          suffixIcon: value.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  icon: Icon(Icons.close_rounded, size: 22, color: muted),
                  onPressed: () {
                    controller.clear();
                    onClear?.call();
                  },
                ),
          border: rest,
          enabledBorder: rest,
          focusedBorder: rest.copyWith(
            borderSide: BorderSide(color: scheme.primary, width: 1.5),
          ),
        ),
      ),
    );
  }
}
