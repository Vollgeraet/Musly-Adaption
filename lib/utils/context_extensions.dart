import 'package:flutter/material.dart';

extension ThemeContextExtension on BuildContext {
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
  ThemeData get theme => Theme.of(this);
  TextTheme get textTheme => Theme.of(this).textTheme;
  ColorScheme get colorScheme => Theme.of(this).colorScheme;

  /// Die in den Einstellungen gewählte Akzentfarbe.
  Color get accentColor => Theme.of(this).colorScheme.primary;

  /// Akzentfarbe, abgedunkelt auf [background]. [strength] von 0 bis 1.
  Color accentTint(double strength, Color background) => Color.alphaBlend(
      accentColor.withValues(alpha: strength), background);
}
