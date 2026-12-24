import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../utils/context_extensions.dart';
import 'settings_icon_badge.dart';

const settingsTilePadding = EdgeInsets.symmetric(horizontal: 16, vertical: 4);

TextStyle settingsSubtitleStyle(BuildContext context) => TextStyle(
      fontSize: 13,
      color: context.isDark
          ? AppTheme.darkSecondaryText
          : AppTheme.lightSecondaryText,
    );

/// Einstellungszeile mit Symbol, Text und Schalter.
class SettingsSwitchTile extends StatelessWidget {
  final IconData icon;
  final List<Color> colors;
  final String title;
  final String? subtitle;
  final bool value;

  /// null = ausgegraut.
  final ValueChanged<bool>? onChanged;

  const SettingsSwitchTile({
    super.key,
    required this.icon,
    required this.colors,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onChanged == null ? 0.4 : 1,
      child: ListTile(
        contentPadding: settingsTilePadding,
        leading: SettingsIconBadge(icon: icon, gradientColors: colors),
        title: Text(title, style: const TextStyle(fontSize: 16)),
        subtitle: subtitle == null
            ? null
            : Text(subtitle!, style: settingsSubtitleStyle(context)),
        trailing: CupertinoSwitch(
          value: value,
          activeTrackColor: Theme.of(context).colorScheme.primary,
          onChanged: onChanged,
        ),
        onTap: onChanged == null ? null : () => onChanged!(!value),
      ),
    );
  }
}
