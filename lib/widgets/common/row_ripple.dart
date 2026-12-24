import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:musly/utils/context_extensions.dart';

/// 1.37.0: Antippen einer Titelzeile wie in Musicolet: eine weiche Welle in der
/// Akzentfarbe läuft vom Finger aus schnell über die ganze Zeile, bleibt beim
/// Halten stehen und verblasst nach dem Loslassen.
class RowRipple extends InteractiveInkFeature {
  static const InteractiveInkFeatureFactory factory = _RowRippleFactory();

  static Color colorOf(BuildContext context) =>
      context.accentColor.withValues(alpha: 0.32);

  static ThemeData? _themeFrom;
  static ThemeData? _theme;

  /// Theme für Zeilen, die kein eigenes InkWell haben (ListTile).
  static ThemeData themeOf(BuildContext context) {
    final from = Theme.of(context);
    if (!identical(from, _themeFrom)) {
      _themeFrom = from;
      _theme = from.copyWith(
        splashFactory: factory,
        splashColor: colorOf(context),
        highlightColor: Colors.transparent,
      );
    }
    return _theme!;
  }

  static const _growTime = Duration(milliseconds: 110);
  static const _fadeTime = Duration(milliseconds: 220);

  /// Breite des weichen Rands.
  static const _edge = 70.0;

  final Offset _center;
  final RectCallback? _rect;
  final BorderRadius? _borderRadius;
  final TextDirection _textDirection;
  final double _reach;
  final int _seed;

  late final AnimationController _grow;
  late final AnimationController _fade;
  bool _released = false;

  RowRipple({
    required super.controller,
    required super.referenceBox,
    required super.color,
    required Offset position,
    required TextDirection textDirection,
    required bool contained,
    RectCallback? rectCallback,
    BorderRadius? borderRadius,
    super.customBorder,
    double? radius,
    super.onRemoved,
  }) : _center = position,
       _rect = contained
           ? rectCallback ?? (() => Offset.zero & referenceBox.size)
           : null,
       _borderRadius = borderRadius,
       _textDirection = textDirection,
       _reach =
           radius ??
           (contained
               ? _farthest(
                   rectCallback?.call() ?? Offset.zero & referenceBox.size,
                   position,
                 )
               : Material.defaultSplashRadius),
       _seed = position.hashCode {
    _grow = AnimationController(duration: _growTime, vsync: controller.vsync)
      ..addListener(controller.markNeedsPaint)
      ..addStatusListener((status) {
        // Beim kurzen Tippen die Welle erst zu Ende laufen lassen.
        if (status == AnimationStatus.completed && _released) _fade.forward();
      })
      ..forward();
    _fade = AnimationController(duration: _fadeTime, vsync: controller.vsync)
      ..addListener(controller.markNeedsPaint)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) dispose();
      });
    controller.addInkFeature(this);
  }

  static double _farthest(Rect rect, Offset p) => [
    rect.topLeft,
    rect.topRight,
    rect.bottomLeft,
    rect.bottomRight,
  ].map((corner) => (corner - p).distance).reduce(math.max);

  @override
  void confirm() {
    _released = true;
    if (_grow.isCompleted) _fade.forward();
  }

  @override
  void cancel() => confirm();

  @override
  void dispose() {
    _grow.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  void paintFeature(Canvas canvas, Matrix4 transform) {
    final color = this.color.withValues(
      alpha: this.color.a * (1 - _fade.value),
    );
    canvas.save();
    canvas.transform(transform.storage);
    final rect = _rect?.call();
    if (rect != null) {
      final border = customBorder;
      if (border != null) {
        canvas.clipPath(
          border.getOuterPath(rect, textDirection: _textDirection),
        );
      } else if (_borderRadius != null) {
        canvas.clipRRect(_borderRadius!.toRRect(rect));
      } else {
        canvas.clipRect(rect);
      }
    }
    final t = _grow.value;
    if (rect != null && t == 1) {
      canvas.drawRect(rect, Paint()..color = color);
    } else {
      final radius = math.max((_reach + _edge) * t, 1.0);
      final solid = ((radius - _edge) / radius).clamp(0.0, 1.0);
      canvas.drawCircle(
        _center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [color, color, color.withValues(alpha: 0)],
            stops: [0, solid, 1],
          ).createShader(Rect.fromCircle(center: _center, radius: radius)),
      );
      _paintSparkles(canvas, radius);
    }
    canvas.restore();
  }

  /// Das feine Glitzern am Rand der Welle (ab Android 12).
  void _paintSparkles(Canvas canvas, double radius) {
    final random = math.Random(_seed);
    final points = [
      for (var i = 0; i < 90; i++)
        _center +
            Offset.fromDirection(
              random.nextDouble() * 2 * math.pi,
              radius - _edge * random.nextDouble(),
            ),
    ];
    for (final p in points) {
      canvas.drawCircle(p, 0.5, Paint()..color = const Color(0x40FFFFFF));
    }
  }
}

class _RowRippleFactory extends InteractiveInkFeatureFactory {
  const _RowRippleFactory();

  @override
  InteractiveInkFeature create({
    required MaterialInkController controller,
    required RenderBox referenceBox,
    required Offset position,
    required Color color,
    required TextDirection textDirection,
    bool containedInkWell = false,
    RectCallback? rectCallback,
    BorderRadius? borderRadius,
    ShapeBorder? customBorder,
    double? radius,
    VoidCallback? onRemoved,
  }) => RowRipple(
    controller: controller,
    referenceBox: referenceBox,
    position: position,
    color: color,
    textDirection: textDirection,
    contained: containedInkWell,
    rectCallback: rectCallback,
    borderRadius: borderRadius,
    customBorder: customBorder,
    radius: radius,
    onRemoved: onRemoved,
  );
}
