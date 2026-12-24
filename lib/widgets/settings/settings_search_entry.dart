import 'package:flutter/widgets.dart';

/// Macht eine Einstellung, die kein ListTile ist, für die Suche auffindbar.
class SettingsSearchEntry extends StatelessWidget {
  final String title;
  final String? hint;
  final Widget child;

  const SettingsSearchEntry({
    super.key,
    required this.title,
    this.hint,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => child;
}
