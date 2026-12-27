import 'package:flutter/material.dart';
import 'package:wowgallery/core/design_tokens.dart';
import 'package:wowgallery/core/host_strings.dart';

enum CreatorLibraryPresence { unknown, absent, present }

class GalleryCreatorChip extends StatelessWidget {
  const GalleryCreatorChip({
    required this.label,
    required this.presence,
    this.onPressed,
    super.key,
  });

  final String label;
  final CreatorLibraryPresence presence;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    final present = presence == CreatorLibraryPresence.present;
    final color = present ? tokens.success : tokens.muted;
    return Semantics(
      label: present ? ht('rAlreadyInMyLibrary20', [label]) : label,
      button: onPressed != null,
      child: ActionChip(
        onPressed: onPressed,
        side: BorderSide(color: color),
        backgroundColor: present
            ? color.withValues(alpha: 0.10)
            : Colors.transparent,
        avatar: present
            ? Icon(Icons.check_circle_outline, size: 16, color: color)
            : null,
        label: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(
            context,
          ).textTheme.labelMedium?.copyWith(color: color),
        ),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.padded,
      ),
    );
  }
}
