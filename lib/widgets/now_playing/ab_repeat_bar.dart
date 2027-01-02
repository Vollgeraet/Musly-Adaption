import 'package:flutter/material.dart';

import '../../providers/player_provider.dart';
import '../../theme/app_theme.dart';
import '../common/musicolet_menu.dart';

/// v139: Leiste der A-B-Wiederholung (über die ganze Breite, Grau der
/// Navigationsleiste): Symbol (verwirft A/B), Felder A – B, X (schließt).
class AbRepeatBar extends StatelessWidget {
  final PlayerProvider provider;
  const AbRepeatBar({super.key, required this.provider});

  static String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Widget _field(String label, Duration? value, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 35,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFF3D3D3D), width: 1),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            value == null ? label : _fmt(value),
            style: const TextStyle(color: Color(0xFFBBBBBB), fontSize: 16),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const grey = Color(0xFF8A8A8A);
    return Container(
      height: 46,
      color: AppTheme.navBarDark,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: [
          IconButton(
            tooltip: 'A-B-Werte verwerfen',
            onPressed: provider.clearAbRepeat,
            icon: const AbRepeatIcon(size: 22, color: grey),
          ),
          const SizedBox(width: 2),
          SizedBox(
            width: 210,
            child: Row(
              children: [
                _field('A', provider.abA, provider.setAbA),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Text('-',
                      style: TextStyle(color: grey, fontSize: 16)),
                ),
                _field('B', provider.abB, provider.setAbB),
              ],
            ),
          ),
          const Spacer(),
          IconButton(
            tooltip: 'A-B-Wiederholung schließen',
            onPressed: provider.closeAbRepeat,
            icon: const Icon(Icons.close_rounded, color: Colors.white, size: 26),
          ),
        ],
      ),
    );
  }
}
