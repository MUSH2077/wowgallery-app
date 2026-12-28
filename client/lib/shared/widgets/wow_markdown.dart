import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

/// Rendering a document grants neither network access nor permission to open
/// a URL. The owner must check the destination against its own policy.
class WowMarkdown extends StatelessWidget {
  const WowMarkdown({
    super.key,
    required this.data,
    required this.onLink,
    this.selectable = false,
  });
  final String data;
  final ValueChanged<Uri?> onLink;
  final bool selectable;

  @override
  Widget build(BuildContext context) => MarkdownBody(
    data: data,
    selectable: selectable,
    imageBuilder: (_, title, alt) => Text(alt ?? title ?? ''),
    onTapLink: (_, href, _) => onLink(href == null ? null : Uri.tryParse(href)),
  );
}
