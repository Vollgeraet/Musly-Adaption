import 'package:flutter/widgets.dart';

/// v182: Name der Liste, aus der ein Song gestartet wird (z. B. Name der
/// Wiedergabeliste). Wird zum Namen der neuen Warteschlange.
class QueueSourceName extends InheritedWidget {
  final String name;

  const QueueSourceName({super.key, required this.name, required super.child});

  static String? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<QueueSourceName>()
      ?.name;

  /// Ohne Abhängigkeit (für Callbacks).
  static String? read(BuildContext context) => context
      .getInheritedWidgetOfExactType<QueueSourceName>()
      ?.name;

  @override
  bool updateShouldNotify(QueueSourceName oldWidget) =>
      oldWidget.name != name;
}
