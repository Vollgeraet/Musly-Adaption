import 'package:flutter/material.dart';
import 'package:musly/theme/app_theme.dart';
import 'package:path/path.dart' as p;
import 'package:musly/widgets/settings/settings_search_entry.dart';

/// 1.29.0: Gemeinsames Aussehen der Seiten und Fenster für lokale Musik
/// (Vorbild Musicolet, Farben aus dem Design der App).
class LocalUi {
  final bool dark;
  final Color accent;
  const LocalUi._(this.dark, this.accent);

  factory LocalUi.of(BuildContext context) {
    final theme = Theme.of(context);
    return LocalUi._(
        theme.brightness == Brightness.dark, theme.colorScheme.primary);
  }

  Color get page => dark ? AppTheme.darkBackground : AppTheme.lightBackground;
  Color get bar => dark ? AppTheme.navBarDark : Colors.white;
  Color get dialog => dark ? const Color(0xFF323232) : Colors.white;
  Color get text => dark ? Colors.white : Colors.black;
  Color get muted => dark ? AppTheme.darkSecondaryText : Colors.black54;
  Color get line => dark ? const Color(0xFF4A4A4A) : const Color(0xFFCCCCCC);

  TextStyle style(double size, {Color? color, FontWeight? weight}) =>
      TextStyle(
          fontSize: size, height: 1.35, color: color ?? text, fontWeight: weight);
}

/// Textknopf in Großbuchstaben, wie in den Fenstern von Musicolet.
class LocalTextButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  const LocalTextButton(this.label, {super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) => TextButton(
        style: TextButton.styleFrom(foregroundColor: LocalUi.of(context).accent),
        onPressed: onPressed,
        child: Text(label.toUpperCase(),
            style: const TextStyle(fontSize: 14.5, letterSpacing: 0.8)),
      );
}

class LocalDialog extends StatelessWidget {
  final String? title;
  final Widget? titleAction;
  final Widget child;
  final List<Widget> actions;
  final MainAxisAlignment actionsAlignment;

  const LocalDialog({
    super.key,
    this.title,
    this.titleAction,
    required this.child,
    required this.actions,
    this.actionsAlignment = MainAxisAlignment.end,
  });

  @override
  Widget build(BuildContext context) {
    final ui = LocalUi.of(context);
    return Dialog(
      backgroundColor: ui.dialog,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 26, vertical: 40),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 16, 4),
                child: Row(
                  children: [
                    Expanded(child: Text(title!, style: ui.style(20))),
                    if (titleAction != null) titleAction!,
                  ],
                ),
              ),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(24, title == null ? 22 : 8, 24, 8),
                child: child,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 12, 12),
              child: Row(mainAxisAlignment: actionsAlignment, children: actions),
            ),
          ],
        ),
      ),
    );
  }
}

/// Seite mit dunkler Kopfzeile.
class LocalPage extends StatelessWidget {
  final String title;
  final List<Widget> actions;
  final Widget body;
  const LocalPage(
      {super.key,
      required this.title,
      this.actions = const [],
      required this.body});

  @override
  Widget build(BuildContext context) {
    final ui = LocalUi.of(context);
    return Scaffold(
      backgroundColor: ui.page,
      appBar: AppBar(
        backgroundColor: ui.bar,
        foregroundColor: ui.text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(title, style: ui.style(21)),
        actions: actions,
      ),
      body: SafeArea(top: false, child: body),
    );
  }
}

/// Zeile mit Text und Kästchen rechts.
class LocalCheckRow extends StatelessWidget {
  final String? title;
  final String description;
  final bool value;
  final ValueChanged<bool>? onChanged;
  const LocalCheckRow({
    super.key,
    this.title,
    required this.description,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final ui = LocalUi.of(context);
    return SettingsSearchEntry(
      title: title ?? description,
      hint: title == null ? null : description,
      child: InkWell(
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: Opacity(
          opacity: onChanged == null ? 0.4 : 1,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 14, 12, 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (title != null) Text(title!, style: ui.style(16.5)),
                      Text(description, style: ui.style(14, color: ui.muted)),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                IgnorePointer(
                  child: Checkbox(
                    value: value,
                    onChanged: (_) {},
                    activeColor: ui.accent,
                    checkColor: AppTheme.onAccent(ui.accent),
                    side: BorderSide(color: ui.muted, width: 2),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Zeile mit Kästchen oder Kreis links, für Auswahlfenster.
class LocalChoiceRow extends StatelessWidget {
  final String label;
  final bool selected;
  final bool radio;
  final VoidCallback? onTap;
  const LocalChoiceRow(
      {super.key,
      required this.label,
      required this.selected,
      this.radio = false,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    final ui = LocalUi.of(context);
    final IconData icon;
    if (radio) {
      icon = selected ? Icons.radio_button_checked : Icons.radio_button_off;
    } else {
      icon = selected ? Icons.check_box : Icons.check_box_outline_blank;
    }
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Icon(icon,
                size: 24,
                color: onTap == null
                    ? ui.muted.withValues(alpha: 0.5)
                    : (selected ? ui.accent : ui.muted)),
            const SizedBox(width: 20),
            Expanded(child: Text(label, style: ui.style(16))),
          ],
        ),
      ),
    );
  }
}

/// Unterstrichener Verweis.
class LocalLink extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final double size;
  const LocalLink(this.label, {super.key, required this.onTap, this.size = 15});

  @override
  Widget build(BuildContext context) {
    final ui = LocalUi.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Text(label,
            style: ui.style(size, color: ui.muted).copyWith(
                decoration: TextDecoration.underline,
                decorationColor: ui.muted)),
      ),
    );
  }
}

const _internalStorage = '/storage/emulated/0';

String storageName(String root) {
  if (root == _internalStorage) return 'Interner Speicher';
  if (root.startsWith('/storage/')) return 'SD-Karte (${p.basename(root)})';
  return root;
}

/// "Interner Speicher › Music › Rock"
String folderLabel(String path) {
  final parts = p.split(path);
  final int rootLength;
  if (p.equals(path, _internalStorage) || p.isWithin(_internalStorage, path)) {
    rootLength = 4;
  } else if (path.startsWith('/storage/') && parts.length > 2) {
    rootLength = 3;
  } else {
    return path;
  }
  return [
    storageName(p.joinAll(parts.take(rootLength))),
    ...parts.skip(rootLength),
  ].join(' › ');
}
