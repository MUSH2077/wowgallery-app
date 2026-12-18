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
  Widget build(BuildContext context) => Semantics(
    label: ht('hSource301', [label]),
    child: Container(
      constraints: const BoxConstraints(maxWidth: 96),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: sourceContrast(background, preferred: foreground),
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}
