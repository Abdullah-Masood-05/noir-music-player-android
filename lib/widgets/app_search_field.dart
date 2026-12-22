import 'package:flutter/material.dart';

/// The search bar shared by Discover and the Library: a flat, fully rounded
/// field, at least 56 dp tall, that grows with large system text.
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
    final scheme = Theme.of(context).colorScheme;
    // A step away from the surface, so the fill shows in light and dark.
    final fill = Color.alphaBlend(
      scheme.onSurface.withValues(alpha: 0.08),
      scheme.surface,
    );
    final muted = scheme.onSurface.withValues(alpha: 0.65);
    // Larger than half of any height the field reaches: always a stadium.
    const rest = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(100)),
      borderSide: BorderSide.none,
    );

    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) => TextField(
        controller: controller,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        textInputAction: textInputAction,
        textAlignVertical: TextAlignVertical.center,
        style: TextStyle(fontSize: 16, color: scheme.onSurface),
        decoration: InputDecoration(
          hintText: hintText,
          hintMaxLines: 1,
          hintStyle: TextStyle(fontSize: 16, color: muted),
          filled: true,
          fillColor: fill,
          constraints: const BoxConstraints(minHeight: minHeight),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 16,
          ),
          prefixIcon: Icon(Icons.search, size: 24, color: muted),
          suffixIcon: value.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  icon: Icon(Icons.clear, size: 24, color: muted),
                  onPressed: () {
                    controller.clear();
                    onClear?.call();
                  },
                ),
          border: rest,
          enabledBorder: rest,
          focusedBorder: rest.copyWith(borderSide: BorderSide(color: muted)),
        ),
      ),
    );
  }
}
