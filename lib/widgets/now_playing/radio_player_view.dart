import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/radio_station.dart';
import '../../providers/player_provider.dart';
import '../../screens/player/equalizer_screen.dart';
import '../../theme/app_theme.dart';
import '../../utils/context_extensions.dart';
import 'playback_controls.dart';
import 'volume_quick_popup.dart';

/// 1.38.0: Player-Ansicht für Internetradio. Aufbau und Maße der unteren
/// Tasten wie bei Titeln; Zurück/Weiter und die Fortschrittsleiste gibt es
/// bei einem Livestream nicht.
class RadioPlayerView extends StatefulWidget {
  final RadioStation station;

  const RadioPlayerView({super.key, required this.station});

  @override
  State<RadioPlayerView> createState() => _RadioPlayerViewState();
}

class _RadioPlayerViewState extends State<RadioPlayerView> {
  bool _showVolume = false;

  @override
  Widget build(BuildContext context) {
    final system = MediaQueryData.fromView(View.of(context)).padding;
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final accent = context.accentColor;
    final dark = ThemeData.dark();

    return Theme(
      data: dark.copyWith(
        colorScheme: dark.colorScheme.copyWith(
            primary: accent, onPrimary: AppTheme.onAccent(accent)),
      ),
      child: Scaffold(
        backgroundColor: const Color(0xFF303030),
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            Positioned.fill(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  landscape ? system.left : 0,
                  system.top + (landscape ? 8 : 52),
                  landscape ? system.right : 0,
                  // Play sitzt auf derselben Höhe wie bei Titeln.
                  (system.bottom - 44).clamp(0.0, 1000.0) + 8.75,
                ),
                child: landscape
                    ? Row(
                        children: [
                          const Expanded(flex: 5, child: _RadioCover()),
                          Expanded(
                            flex: 6,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: _controls(accent),
                            ),
                          ),
                        ],
                      )
                    : Column(
                        children: [
                          const Expanded(child: _RadioCover()),
                          ..._controls(accent),
                        ],
                      ),
              ),
            ),
            Positioned(
              top: system.top + (landscape ? 4 : 14),
              right: 8 + (landscape ? system.right : 0),
              child: IconButton(
                tooltip: 'Radio beenden',
                icon: const Icon(Icons.close_rounded,
                    color: Colors.white, size: 28),
                onPressed: () => context.read<PlayerProvider>().stopRadio(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _controls(Color accent) => [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 10),
          child: Column(
            children: [
              Text(
                widget.station.name,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Internetradio',
                style: TextStyle(
                  fontSize: 14,
                  color: Colors.white.withValues(alpha: 0.75),
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 17),
            child: Center(
              child: _showVolume
                  ? const VolumeQuickPopup()
                  : _RadioStatus(accent: accent),
            ),
          ),
        ),
        const SizedBox(height: 11.5),
        Builder(
          builder: (context) => Padding(
            padding: playbackControlsPadding(context),
            child: Selector<PlayerProvider, bool>(
              selector: (_, p) => p.isPlaying || p.radioConnecting,
              builder: (context, playing, _) => PlaybackControls(
                isPlaying: playing,
                canSkip: false,
                isVolumePopupActive: _showVolume,
                isRepeatEnabled: false,
                accentColor: accent,
                onPlayPause: context.read<PlayerProvider>().togglePlayPause,
                onNext: () {},
                onPrevious: () {},
                onVolumeTap: () => setState(() => _showVolume = !_showVolume),
                onEqualizerTap: () => EqualizerScreen.open(this.context),
                onRepeatToggle: () {},
              ),
            ),
          ),
        ),
      ];
}

/// Anstelle der Fortschrittsleiste: "LIVE", "Verbinde …" oder "Pausiert".
class _RadioStatus extends StatelessWidget {
  final Color accent;

  const _RadioStatus({required this.accent});

  @override
  Widget build(BuildContext context) {
    return Selector<PlayerProvider, (bool, bool)>(
      selector: (_, p) => (p.radioConnecting, p.isPlaying),
      builder: (context, state, _) {
        final (connecting, playing) = state;
        final live = playing && !connecting;
        final color = live ? accent : Colors.white54;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (live) ...[
              Icon(Icons.circle, size: 8, color: color),
              const SizedBox(width: 6),
            ],
            Text(
              connecting ? 'Verbinde …' : (live ? 'LIVE' : 'Pausiert'),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: color,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RadioCover extends StatelessWidget {
  const _RadioCover();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 8),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: AspectRatio(
            aspectRatio: 1,
            child: DecoratedBox(
              // Farben wie in der Liste "Radiosender".
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF5856D6), Color(0xFF007AFF)],
                ),
                borderRadius: BorderRadius.circular(6),
              ),
              child: const FractionallySizedBox(
                widthFactor: 0.45,
                heightFactor: 0.45,
                child: FittedBox(
                  child: Icon(CupertinoIcons.radiowaves_right,
                      color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
