import 'package:flutter/material.dart';

enum AppThemeMode {
  dark,
  oled,
  light;

  String get id => name;

  String get label => switch (this) {
    AppThemeMode.dark => 'Тёмная',
    AppThemeMode.oled => 'OLED',
    AppThemeMode.light => 'Светлая',
  };

  static AppThemeMode fromId(String? raw) => switch (raw) {
    'oled' => AppThemeMode.oled,
    'light' => AppThemeMode.light,
    _ => AppThemeMode.dark,
  };
}

const kAccent = Color(0xFFFF7B46);
const kDarkBg = Color(0xFF0E0F13);
const kDarkSurface = Color(0xFF1C1D23);
const kOledBg = Color(0xFF000000);
const kOledSurface = Color(0xFF0B0E11);
const kLightBg = Color(0xFFF3F6F8);
const kLightSurface = Color(0xFFFFFFFF);

/// Zero-blur, zero-heavy-shadow Material 3 themes tuned for low-end PCs & TVs.
ThemeData buildZonanTheme(AppThemeMode mode) {
  final (brightness, bg, surface, onSurface, border) = switch (mode) {
    AppThemeMode.dark => (
      Brightness.dark,
      kDarkBg,
      kDarkSurface,
      Colors.white,
      const Color(0xFF303137),
    ),
    AppThemeMode.oled => (
      Brightness.dark,
      kOledBg,
      kOledSurface,
      Colors.white,
      const Color(0xFF22282E),
    ),
    AppThemeMode.light => (
      Brightness.light,
      kLightBg,
      kLightSurface,
      const Color(0xFF101920),
      const Color(0xFFD0DAE1),
    ),
  };
  final accent = mode == AppThemeMode.light ? const Color(0xFFB63B10) : kAccent;

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    scaffoldBackgroundColor: bg,
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: accent,
      onPrimary: mode == AppThemeMode.light
          ? Colors.white
          : const Color(0xFF221006),
      secondary: accent,
      onSecondary: mode == AppThemeMode.light
          ? Colors.white
          : const Color(0xFF221006),
      error: const Color(0xFFE57373),
      onError: Colors.black,
      primaryContainer: accent.withValues(alpha: .17),
      onPrimaryContainer: accent,
      secondaryContainer: accent.withValues(alpha: .17),
      onSecondaryContainer: accent,
      surface: surface,
      surfaceContainer: surface,
      surfaceContainerHigh: surface,
      outline: border,
      outlineVariant: border,
      onSurface: onSurface,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: surface,
      selectedColor: accent,
      labelStyle: TextStyle(fontWeight: FontWeight.w600, color: onSurface),
      shape: const StadiumBorder(),
      side: BorderSide.none,
      showCheckmark: false,
      secondaryLabelStyle: TextStyle(
        color: brightness == Brightness.dark ? Colors.black : Colors.white,
        fontWeight: FontWeight.w700,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: bg,
      showDragHandle: true,
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: border),
      ),
    ),
    focusColor: accent.withValues(alpha: 0.28),
    dividerColor: border,
    visualDensity: VisualDensity.standard,
  );
}

/// High-contrast, blur-free focus border wrapper designed for 10-foot TV D-pad.
class TvFocusFrame extends StatefulWidget {
  const TvFocusFrame({
    super.key,
    required this.child,
    this.onPressed,
    this.borderRadius = 10,
    this.autofocus = false,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final double borderRadius;
  final bool autofocus;

  @override
  State<TvFocusFrame> createState() => _TvFocusFrameState();
}

class _TvFocusFrameState extends State<TvFocusFrame> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return FocusableActionDetector(
      autofocus: widget.autofocus,
      onShowFocusHighlight: (v) {
        if (_focused != v) setState(() => _focused = v);
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onPressed?.call();
            return null;
          },
        ),
      },
      child: GestureDetector(
        onTap: widget.onPressed,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            border: Border.all(
              color: _focused ? accent : Colors.transparent,
              width: _focused ? 3 : 1,
            ),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
