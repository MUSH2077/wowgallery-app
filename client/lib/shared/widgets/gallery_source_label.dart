import 'package:flutter/material.dart';
import '../../core/host_strings.dart';

Color sourceContrast(Color background, {Color? preferred}) {
  double contrast(Color color) {
    final a = color.computeLuminance(), b = background.computeLuminance();
    return (a > b ? a + .05 : b + .05) / (a > b ? b + .05 : a + .05);
  }

  if (preferred != null && contrast(preferred) >= 4.5) return preferred;
  return contrast(Colors.white) >= contrast(Colors.black)
      ? Colors.white
      : Colors.black;
}

class GallerySourceLabel extends StatelessWidget {
  const GallerySourceLabel(
    this.label, {
    required this.foreground,
    required this.background,
    super.key,
  });
  final String label;
  final Color foreground, background;
  @override
  Widget build(BuildContext context) {
    final resolvedForeground = sourceContrast(
      background,
      preferred: foreground,
    );
    return Semantics(
      label: ht('hSource301', [label]),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 96),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.3),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: foreground.withValues(alpha: 0.34),
            width: 0.7,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 4.5,
              height: 4.5,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: resolvedForeground,
              ),
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: resolvedForeground,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
