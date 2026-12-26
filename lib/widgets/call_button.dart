import 'package:flutter/material.dart';

const callGreen = Color(0xFF2EA043);
const callRed = Color(0xFFDA3633);

/// A round, labeled button as phone apps use on call screens.
class CallButton extends StatelessWidget {
  const CallButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.color = const Color(0xFF2A2A2A),
    this.iconColor = Colors.white,
    this.size = 64,
  });

  /// A switch: white while it is on.
  const CallButton.toggle({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    required bool on,
    this.size = 64,
  }) : color = on ? Colors.white : const Color(0xFF2A2A2A),
       iconColor = on ? Colors.black : Colors.white;

  final String label;
  final IconData icon;
  final Color color;
  final Color iconColor;
  final double size;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: label,
      excludeSemantics: true,
      onTap: onPressed,
      child: Opacity(
        opacity: onPressed == null ? 0.4 : 1,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              color: color,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onPressed,
                child: SizedBox.square(
                  dimension: size,
                  child: Icon(icon, size: size * 0.44, color: iconColor),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: const TextStyle(fontSize: 13, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }
}
