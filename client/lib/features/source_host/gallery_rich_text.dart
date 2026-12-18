import 'package:wowgallery/plugins/source_browse_policy.dart';
import '../../core/host_strings.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../plugins/source_registry.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_toast.dart';

Uri? galleryLink(String value, [String? base]) {
  try {
    final uri = Uri.tryParse(value);
    if (uri == null) return null;
    final resolved = uri.hasScheme
        ? uri
        : Uri.tryParse(base ?? '')?.resolveUri(uri);
    return resolved != null &&
            {'http', 'https'}.contains(resolved.scheme) &&
            resolved.host.isNotEmpty &&
            resolved.userInfo.isEmpty
        ? resolved
        : null;
  } on FormatException {
    return null;
  }
}

/// Parses text only. It never runs scripts, frames, styles, or embedded network content.
class GalleryRichText extends StatefulWidget {
  const GalleryRichText(
    this.text, {
    this.baseUrl,
    this.emojis = const [],
    this.inlineLinks = const [],
    this.registry,
    this.reference,
    this.htmlContent = true,
    this.maxLines,
    this.overflow,
    this.linkColor,
    this.underlineLinks = true,
    this.onTap,
    this.selectable = true,
    this.interactive = true,
    this.videoDuration,
    this.onVideoTimestamp,
    super.key,
  });
  final String text;
  final bool htmlContent;
  final int? maxLines;
  final TextOverflow? overflow;
  final Color? linkColor;
  final bool underlineLinks;
  final VoidCallback? onTap;
  final bool selectable;
  final bool interactive;

  /// Plain-text timestamps are linked only within this exact video duration.
  final Duration? videoDuration;
  final ValueChanged<Duration>? onVideoTimestamp;
  final String? baseUrl;
  final List<Map<String, dynamic>> emojis;
  final List<Map<String, dynamic>> inlineLinks;
  final SourceRegistry? registry;
  final WorkRef? reference;
  @override
  State<GalleryRichText> createState() => _GalleryRichTextState();
}

class _GalleryRichTextState extends State<GalleryRichText> {
  final _gestures = <TapGestureRecognizer>[];
  void _clear() {
    for (final gesture in _gestures) {
      gesture.dispose();
    }
    _gestures.clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    _clear();
    final baseStyle = Theme.of(context).textTheme.bodyMedium!;
    final linkStyle = baseStyle.copyWith(
      color: widget.linkColor ?? Theme.of(context).colorScheme.primary,
      decoration: widget.underlineLinks
          ? TextDecoration.underline
          : TextDecoration.none,
    );
    final registry = widget.registry, reference = widget.reference;
    final session = reference == null
        ? null
        : registry?.browseSessionContext(reference.instanceId);
    bool current() =>
        registry == null ||
        reference == null ||
        (registry.store.metadata(reference.instanceId)?.enabled == true &&
            registry.packages.isEnabled(
              registry.store.metadata(reference.instanceId)!.pluginId,
            ) &&
            !registry.accountNeedsLogin(reference.instanceId) &&
            registry.browseSessionContext(reference.instanceId) == session);
    InlineSpan plainSpan(String text, TextStyle style) {
      if (!widget.interactive || widget.onTap == null) {
        return TextSpan(text: text, style: style);
      }
      final gesture = TapGestureRecognizer()
        ..onTap = () {
          if (current()) widget.onTap!();
        };
      _gestures.add(gesture);
      return TextSpan(text: text, style: style, recognizer: gesture);
    }

    InlineSpan link(String label, Uri uri, TextStyle style, {String? query}) {
      if (!widget.interactive) {
        return TextSpan(text: label, style: style.merge(linkStyle));
      }
      final gesture = TapGestureRecognizer()
        ..onTap = () async {
          if (!current()) return;
          if (query == null && widget.onTap != null) {
            widget.onTap!();
            return;
          }
          if (query != null &&
              query.trim().isNotEmpty &&
              query.length <= 4096 &&
              registry != null &&
              reference != null &&
              registry
                      .cachedDescription(reference.instanceId)
                      ?.search
                      .inlineTags ==
                  true) {
            final target = registry
                .cachedDescription(reference.instanceId)
                ?.tagDestination(query);
            if (target != null) {
              context.push(
                browsePath(
                  reference.instanceId,
                  target.operation,
                  target.parameters,
                ),
              );
              return;
            }
          }
          try {
            if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
                context.mounted) {
              showWowToast(
                context,
                ht('hCouldNotOpenThisLink519'),
                tone: WowToastTone.error,
              );
            }
          } catch (_) {
            if (context.mounted) {
              showWowToast(
                context,
                ht('hCouldNotOpenThisLink519'),
                tone: WowToastTone.error,
              );
            }
          }
        };
      _gestures.add(gesture);
      return TextSpan(
        text: label,
        style: style.merge(linkStyle),
        recognizer: gesture,
      );
    }

    List<InlineSpan> plain(String text, TextStyle style) {
      final result = <InlineSpan>[];
      final duration = widget.videoDuration;
      final seek = widget.onVideoTimestamp;
      final time = widget.interactive && duration != null && seek != null;
      final declaredLinks = <String, Uri>{};
      final emojiByToken = <String, Map<String, dynamic>>{};
      for (final entry in widget.inlineLinks.take(96)) {
        final token = entry['token'], url = entry['url'];
        if (token is! String ||
            token.isEmpty ||
            token.length > 128 ||
            url is! String) {
          continue;
        }
        final uri = galleryLink(url);
        if (uri != null) declaredLinks[token] = uri;
      }
      for (final emoji in widget.emojis) {
        final token = emoji['token'];
        if (token is String && token.isNotEmpty && token.length <= 80) {
          emojiByToken[token] = emoji;
        }
      }
      final tokens =
          {
              ...declaredLinks.keys,
              ...emojiByToken.keys,
            }.where(text.contains).toList()
            ..sort((a, b) => b.length.compareTo(a.length));
      final pattern = RegExp(
        [
          ...tokens.map(RegExp.escape),
          r'https?://[^\s<>]+',
          if (time)
            r'(?<![0-9:：])(?:[0-9]{1,2}[:：])?[0-9]{1,3}[:：][0-5][0-9](?![0-9:：])',
        ].join('|'),
      );
      var start = 0;
      for (final match in pattern.allMatches(text)) {
        if (match.start > start) {
          result.add(plainSpan(text.substring(start, match.start), style));
        }
        final token = match[0]!;
        final position = time ? _videoTimestamp(token) : null;
        final emoji = emojiByToken[token];
        final uri = declaredLinks[token] ?? galleryLink(token);
        if (emoji != null &&
            widget.registry != null &&
            widget.reference != null &&
            emoji['resource'] is Map) {
          result.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Tooltip(
                message: token,
                child: Semantics(
                  label: token,
                  child: SizedBox.square(
                    dimension: 28 * MediaQuery.textScalerOf(context).scale(1),
                    child: SourceImage(
                      registry: widget.registry!,
                      ref: AssetRef(
                        widget.reference!,
                        'emoji-${emoji['id']}',
                        quality: 'thumbnail',
                      ),
                      failure: Text(token, style: style.copyWith(fontSize: 10)),
                      asset: {
                        'thumbnailResource': emoji['resource'],
                        'thumbnailUrl': emoji['resource']['locator'],
                      },
                    ),
                  ),
                ),
              ),
            ),
          );
        } else if (uri != null) {
          result.add(link(token, uri, style));
        } else if (position != null &&
            duration != null &&
            seek != null &&
            position <= duration) {
          final scheme = Theme.of(context).colorScheme;
          final gesture = TapGestureRecognizer()
            ..onTap = () {
              if (current()) seek(position);
            };
          _gestures.add(gesture);
          result.add(
            TextSpan(
              text: token,
              style: style.copyWith(
                color: widget.linkColor ?? scheme.primary,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
                decoration: TextDecoration.none,
                background: Paint()
                  ..color = scheme.primaryContainer.withValues(alpha: 0.65),
              ),
              recognizer: gesture,
            ),
          );
        } else {
          result.add(plainSpan(token, style));
        }
        start = match.end;
      }
      result.add(plainSpan(text.substring(start), style));
      return result;
    }

    List<InlineSpan> walk(dom.Node node, TextStyle style, int depth) {
      if (depth > 40) return const [];
      if (node is dom.Text) return plain(node.data, style);
      if (node is! dom.Element) {
        return [
          for (final child in node.nodes) ...walk(child, style, depth + 1),
        ];
      }
      final tag = node.localName;
      if ({
        'script',
        'style',
        'iframe',
        'object',
        'form',
        'svg',
        'noscript',
        'template',
      }.contains(tag)) {
        return const [];
      }
      if (tag == 'br') return const [TextSpan(text: '\n')];
      if (tag == 'img') {
        return [TextSpan(text: node.attributes['alt'] ?? '', style: style)];
      }
      if (tag == 'a') {
        final uri = galleryLink(node.attributes['href'] ?? '', widget.baseUrl);
        if (uri != null) {
          return [
            link(
              node.text,
              uri,
              style,
              query: node.attributes['data-search-query'],
            ),
          ];
        }
      }
      final bold = {'strong', 'b', 'h1', 'h2', 'h3', 'h4'}.contains(tag);
      final nextStyle = style.copyWith(
        fontWeight: bold ? FontWeight.bold : style.fontWeight,
        fontStyle: {'em', 'i'}.contains(tag)
            ? FontStyle.italic
            : style.fontStyle,
      );
      return [
        if (tag == 'li') const TextSpan(text: '• '),
        for (final child in node.nodes) ...walk(child, nextStyle, depth + 1),
        if ({'p', 'div', 'li', 'h1', 'h2', 'h3', 'blockquote'}.contains(tag))
          const TextSpan(text: '\n'),
      ];
    }

    final text = widget.text.length > 200000
        ? widget.text.substring(0, 200000)
        : widget.text;
    final content = Text.rich(
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      TextSpan(
        children: widget.htmlContent
            ? walk(html.parseFragment(text), baseStyle, 0)
            : plain(text, baseStyle),
      ),
    );
    return widget.selectable ? SelectionArea(child: content) : content;
  }
}

Duration? _videoTimestamp(String token) {
  if (token.startsWith('(') && token.endsWith(')')) {
    token = token.substring(1, token.length - 1);
  }
  if (!RegExp(
    r'^(?:[0-9]{1,2}[:：])?[0-9]{1,3}[:：][0-5][0-9]$',
  ).hasMatch(token)) {
    return null;
  }
  final fields = token.replaceAll('：', ':').split(':');
  if (fields.length != 2 && fields.length != 3) return null;
  final seconds = int.tryParse(fields.last);
  final minutes = int.tryParse(fields[fields.length - 2]);
  final hours = fields.length == 3 ? int.tryParse(fields.first) : 0;
  if (seconds == null ||
      minutes == null ||
      hours == null ||
      seconds >= 60 ||
      fields.length == 3 && minutes >= 60) {
    return null;
  }
  return Duration(hours: hours, minutes: minutes, seconds: seconds);
}
