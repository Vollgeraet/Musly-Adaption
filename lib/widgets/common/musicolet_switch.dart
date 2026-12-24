import 'package:flutter/material.dart';

/// v147: Schalter wie in Musicolet (AppCompat-Stil): schmale Spur 34×14,
/// runder Knopf 20, aus = grau, an = rot mit gedämpft roter Spur.
class MusicoletSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  const MusicoletSwitch(
      {super.key, required this.value, required this.onChanged});

  // v148: kräftigere Farben.
  static const _thumbOff = Color(0xFFD0D0D0);
  static const _trackOff = Color(0xFF6E6E6E);
  static const _thumbOn = Color(0xFFE5141B); // v149: röter
  static const _trackOn = Color(0xFF931217);

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onChanged(!value),
      child: SizedBox(
        width: 48,
        height: 32,
        child: Stack(
          alignment: Alignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 30, // v148: Spur kürzer (vorher 34)
              height: 14,
              decoration: BoxDecoration(
                color: value ? _trackOn : _trackOff,
                borderRadius: BorderRadius.circular(7),
              ),
            ),
            AnimatedAlign(
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeOut,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: value ? _thumbOn : _thumbOff,
                    shape: BoxShape.circle,
                    boxShadow: const [
                      BoxShadow(
                          color: Colors.black45,
                          blurRadius: 2,
                          offset: Offset(0, 1)),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
