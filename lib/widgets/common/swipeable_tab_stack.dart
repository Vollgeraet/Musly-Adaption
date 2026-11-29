import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;

/// Hauptansichten der Navigationsleiste zum seitlichen "Ziehen": Beim Wischen
/// folgt die Ansicht dem Finger, beide Bildschirme sind kurz gleichzeitig zu
/// sehen (wie eine PageView). Besucht gebaute Tabs bleiben erhalten
/// (Scrollposition, Zustand), neue werden erst beim ersten Besuch gebaut.
///
/// Der Tab-Index wird über [index] von außen gesteuert (Tippen auf die
/// Navigationsleiste); Wischen meldet den neuen Tab über [onIndexChanged].
class SwipeableTabStack extends StatefulWidget {
  final ValueListenable<int> index;
  final ValueChanged<int> onIndexChanged;
  final List<Widget> children;

  const SwipeableTabStack({
    super.key,
    required this.index,
    required this.onIndexChanged,
    required this.children,
  });

  @override
  State<SwipeableTabStack> createState() => _SwipeableTabStackState();
}

class _SwipeableTabStackState extends State<SwipeableTabStack> {
  late final PageController _controller =
      PageController(initialPage: widget.index.value);

  @override
  void initState() {
    super.initState();
    widget.index.addListener(_onExternalIndexChange);
  }

  @override
  void didUpdateWidget(SwipeableTabStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      oldWidget.index.removeListener(_onExternalIndexChange);
      widget.index.addListener(_onExternalIndexChange);
    }
  }

  @override
  void dispose() {
    widget.index.removeListener(_onExternalIndexChange);
    _controller.dispose();
    super.dispose();
  }

  void _onExternalIndexChange() {
    if (!_controller.hasClients) return;
    final target = widget.index.value;
    final current = _controller.page?.round() ?? target;
    if (current == target) return;
    if ((current - target).abs() == 1) {
      _controller.animateToPage(
        target,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    } else {
      // Nicht-benachbarter Sprung: ohne Durchblättern (sonst würden die
      // dazwischenliegenden Tabs unnötig gebaut).
      _controller.jumpToPage(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PageView.builder(
      controller: _controller,
      // Nachbar-Tabs schon vorab bauen (nicht erst beim Beginn der Wischgeste):
      // Der Player ist aufwendig, sein erster Aufbau mitten in der Geste ruckelt
      // und kann die Geste abbrechen.
      allowImplicitScrolling: true,
      itemCount: widget.children.length,
      onPageChanged: widget.onIndexChanged,
      itemBuilder: (context, i) => _KeepAlive(child: widget.children[i]),
    );
  }
}

class _KeepAlive extends StatefulWidget {
  final Widget child;
  const _KeepAlive({required this.child});

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
