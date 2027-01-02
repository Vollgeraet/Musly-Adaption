import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../utils/navigation_helper.dart';

/// Seitenabstand links/rechts in Bruchteilen der Bildschirmbreite
/// (0.075 => Panel ist 85 % so breit wie der Bildschirm). Zentral
/// einstellbar, falls die Panels breiter/schmaler wirken sollen.
const double kFloatingPanelSideMargin = 0.075;

/// Oberer und unterer Abstand in Bruchteilen der Bildschirmhöhe. Der
/// untere Abstand ist so gewählt, dass die Navigationsleiste ungefähr zur
/// Hälfte unter dem Panel sichtbar bleibt.
const double kFloatingPanelTopMargin = 0.09;
const double kFloatingPanelBottomMargin = 0.095;

/// Zeigt ein "schwebendes Panel": erscheint sofort ohne Slide-/Fade-
/// Animation, hat auf allen vier Seiten Rand zum Bildschirmrand
/// (Hintergrund und Navigationsleiste bleiben teilweise sichtbar), lässt
/// sich NICHT durch Wischen oder Antippen des Hintergrunds schließen -
/// nur über die System-Zurück-Geste/-Taste oder einen expliziten
/// Schließen-Button im Inhalt selbst.
///
/// [alignment] bestimmt die vertikale Position: unten (Standard) oder
/// z. B. [Alignment.center] für kleine Auswahl-Dialoge.
Future<T?> showFloatingPanel<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  Alignment alignment = Alignment.bottomCenter,
  bool useRootNavigator = true,
  // v92: optional kurz einblenden statt sofort aufpoppen.
  Duration fadeIn = Duration.zero,
  // v135: optional eigene Ränder oben/unten (Bruchteil der Höhe).
  double? topMargin,
  double? bottomMargin,
}) {
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: useRootNavigator,
    barrierLabel: 'Panel',
    // 1.40.1: Am PC gibt es keine Zurück-Taste; Klick daneben oder Esc.
    barrierDismissible: NavigationHelper.isDesktop,
    barrierColor: Colors.black54,
    transitionDuration: fadeIn,
    transitionBuilder: fadeIn == Duration.zero
        ? null
        : (ctx, anim, _, child) {
            // v95: Einblenden mit etwas längerem Auslauf (easeOutQuart);
            // Ausblenden wie bisher nach ca. 0,13 s weg, aber langsam
            // beginnend und schnell endend.
            final curved = CurvedAnimation(
              parent: anim,
              curve: Curves.easeOutQuart,
              reverseCurve:
                  // v96: Einblenden jetzt 0,32 s → Ausblenden bleibt bei ca. 0,13 s.
                  const Interval(0.59, 1.0, curve: Curves.easeOutCubic),
            );
            return FadeTransition(
              opacity: curved,
              child: ScaleTransition(
                scale: Tween(begin: 0.92, end: 1.0).animate(curved), // v96: ausgeprägter
                child: child,
              ),
            );
          },
    pageBuilder: (dialogContext, anim1, anim2) {
      final size = MediaQuery.sizeOf(dialogContext);
      final sideMargin = size.width * kFloatingPanelSideMargin;
      final topM = size.height * (topMargin ?? kFloatingPanelTopMargin);
      final bottomM =
          size.height * (bottomMargin ?? kFloatingPanelBottomMargin);
      return Align(
        alignment: alignment,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              sideMargin, topM, sideMargin, bottomM),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: size.height - topM - bottomM,
              maxWidth: NavigationHelper.isDesktop
                  ? math.min(480, size.width - 2 * sideMargin)
                  : size.width - 2 * sideMargin,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Material(
                color: Colors.transparent,
                child: builder(dialogContext),
              ),
            ),
          ),
        ),
      );
    },
  );
}
