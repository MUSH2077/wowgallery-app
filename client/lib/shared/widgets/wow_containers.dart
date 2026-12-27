import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';

/// Translucent glass surface that degrades to an opaque raised surface when
/// reduced-motion accessibility is enabled or blur is disabled.
class WowGlassSurface extends StatelessWidget {
  const WowGlassSurface({
    required this.child,
    this.borderRadius,
    this.padding = EdgeInsets.zero,
    this.translucent = true,
    this.sigma = WowDesignTokens.glassBlur,
    this.backgroundColor,
    this.borderColor,
    super.key,
  });

  final Widget child;
  final BorderRadiusGeometry? borderRadius;
  final EdgeInsetsGeometry padding;
  final bool translucent;
  final double sigma;
  final Color? backgroundColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final resolvedRadius =
        borderRadius ?? BorderRadius.circular(WowDesignTokens.sheetRadius);
    final useBlur = translucent && !MediaQuery.disableAnimationsOf(context);
    final fill =
        backgroundColor ?? (useBlur ? tokens.glassFill : tokens.raised);
    final stroke = borderColor ?? tokens.glassBorder;
    final body = DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: resolvedRadius,
        border: Border.all(color: stroke, width: 0.5),
      ),
      child: Padding(padding: padding, child: child),
    );
    if (!useBlur) {
      return ClipRRect(borderRadius: resolvedRadius, child: body);
    }
    return ClipRRect(
      borderRadius: resolvedRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: body,
      ),
    );
  }
}

/// One grouped section inside [WowActionSheet].
class WowActionSection {
  const WowActionSection({
    this.title,
    required this.children,
    this.destructive = false,
  });

  final String? title;
  final List<Widget> children;
  final bool destructive;
}

/// Standard grouped action sheet for multi-tier actions.
/// Automatically switches between a bottom sheet on phones and a centered
/// dialog on wide screens (>= 700dp).
class WowActionSheet extends StatelessWidget {
  const WowActionSheet({
    required this.sections,
    this.title,
    this.header,
    this.footer,
    super.key,
  });

  final String? title;
  final Widget? header;
  final List<WowActionSection> sections;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final nonEmpty = sections.where((s) => s.children.isNotEmpty).toList();
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          WowDesignTokens.space16,
          WowDesignTokens.space4,
          WowDesignTokens.space16,
          WowDesignTokens.space16 + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.only(
                  left: WowDesignTokens.space4,
                  bottom: WowDesignTokens.space12,
                ),
                child: Text(title!, style: theme.textTheme.titleLarge),
              ),
            if (header != null) ...[
              header!,
              const SizedBox(height: WowDesignTokens.space12),
            ],
            for (var i = 0; i < nonEmpty.length; i++) ...[
              if (nonEmpty[i].title != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    WowDesignTokens.space8,
                    WowDesignTokens.space4,
                    WowDesignTokens.space8,
                    WowDesignTokens.space8,
                  ),
                  child: Text(
                    nonEmpty[i].title!,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: nonEmpty[i].destructive
                          ? tokens.danger
                          : tokens.muted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              Material(
                color: tokens.surface,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    WowDesignTokens.cardRadius,
                  ),
                  side: BorderSide(
                    color: nonEmpty[i].destructive
                        ? tokens.danger.withValues(alpha: 0.25)
                        : tokens.border,
                    width: 0.5,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var j = 0; j < nonEmpty[i].children.length; j++) ...[
                      if (j > 0)
                        Divider(
                          height: 0.5,
                          thickness: 0.5,
                          indent: WowDesignTokens.space16,
                          color: tokens.border,
                        ),
                      nonEmpty[i].children[j],
                    ],
                  ],
                ),
              ),
              if (i + 1 < nonEmpty.length)
                const SizedBox(height: WowDesignTokens.space12),
            ],
            if (footer != null) ...[
              const SizedBox(height: WowDesignTokens.space12),
              footer!,
            ],
          ],
        ),
      ),
    );
  }
}

/// Presents a [WowActionSheet] responsively as a bottom sheet on phones
/// (including landscape) and as a bounded centered dialog on wide tablets/desktops.
Future<T?> showWowActionSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double wideBreakpoint = WowDesignTokens.expandedBreakpoint,
  double maxWidth = 560,
  bool showDragHandle = true,
  Color? backgroundColor,
  // Drag-resizable pickers and canvas tools need the full bottom edge.
  bool bottomOnly = false,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  final size = MediaQuery.sizeOf(context);
  if (!bottomOnly &&
      size.width >= wideBreakpoint &&
      size.height >= WowDesignTokens.compactBreakpoint) {
    return showDialog<T>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: backgroundColor,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(WowDesignTokens.sheetRadius),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: builder(context),
        ),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: showDragHandle,
    backgroundColor: backgroundColor,
    constraints: BoxConstraints(maxWidth: maxWidth),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(WowDesignTokens.sheetRadius),
      ),
    ),
    builder: builder,
  );
}

/// Standard form/options sheet shell with fixed header, scrollable body, and
/// automatic keyboard inset handling.
class WowFormSheet extends StatelessWidget {
  const WowFormSheet({
    required this.title,
    required this.body,
    this.trailing,
    this.footer,
    this.closeTooltip,
    this.maxHeightFraction,
    this.scrollableFields = false,
    super.key,
  });

  /// Editors with their own scroll view pass scrollable=false.
  factory WowFormSheet.fields({
    required String title,
    required Widget content,
    required List<Widget> actions,
    bool scrollable = true,
  }) => WowFormSheet(
    title: title,
    scrollableFields: scrollable,
    body: Padding(
      padding: const EdgeInsets.symmetric(horizontal: WowDesignTokens.space20),
      child: content,
    ),
    footer: OverflowBar(
      alignment: MainAxisAlignment.end,
      spacing: 8,
      overflowSpacing: 4,
      children: actions,
    ),
  );

  factory WowFormSheet.options({
    required String title,
    required List<Widget> children,
  }) => WowFormSheet(
    title: title,
    body: ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.only(bottom: WowDesignTokens.space16),
      children: children,
    ),
  );

  final String title;
  final Widget body;
  final Widget? trailing;
  final Widget? footer;
  final String? closeTooltip;
  final double? maxHeightFraction;
  final bool scrollableFields;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final theme = Theme.of(context);
    // Keep the same subtree when the IME opens. On a short screen the
    // header and actions must scroll with the fields to leave room for input.
    final compact =
        scrollableFields && MediaQuery.sizeOf(context).height <= 500;
    final form = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            WowDesignTokens.space20,
            WowDesignTokens.space4,
            WowDesignTokens.space8,
            WowDesignTokens.space8,
          ),
          child: Row(
            children: [
              Expanded(child: Text(title, style: theme.textTheme.titleLarge)),
              if (trailing != null) trailing!,
              IconButton(
                tooltip: closeTooltip ?? ht('hClose222'),
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        if (compact)
          body
        else
          Flexible(
            child: scrollableFields ? SingleChildScrollView(child: body) : body,
          ),
        if (footer != null)
          Padding(
            padding: EdgeInsets.fromLTRB(
              WowDesignTokens.space16,
              WowDesignTokens.space8,
              WowDesignTokens.space16,
              WowDesignTokens.space16 + MediaQuery.paddingOf(context).bottom,
            ),
            child: footer!,
          ),
      ],
    );
    final content = Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: compact ? SingleChildScrollView(child: form) : form,
    );
    if (maxHeightFraction == null) return content;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * maxHeightFraction!,
      child: content,
    );
  }
}

/// Presents a [WowFormSheet] responsively as a bottom sheet or centered dialog.
Future<T?> showWowFormSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double wideBreakpoint = WowDesignTokens.expandedBreakpoint,
  double maxWidth = 640,
}) => showWowActionSheet<T>(
  context: context,
  builder: builder,
  wideBreakpoint: wideBreakpoint,
  maxWidth: maxWidth,
);

/// Short naming forms share route-owned field state and keyboard-safe actions.
/// Validation here only rejects blank input. Domain rules stay with the caller.
Future<String?> showWowNameSheet({
  required BuildContext context,
  required String title,
  required String label,
  String? initial,
  String? helper,
  String? confirmLabel,
  String? Function(String)? validator,
  int? maxLength,
}) {
  final form = GlobalKey<FormState>();
  var value = initial ?? '';
  return showWowFormSheet<String>(
    context: context,
    builder: (sheet) {
      void save() {
        if (form.currentState?.validate() == true) {
          Navigator.pop(sheet, value.trim());
        }
      }

      return WowFormSheet.fields(
        title: title,
        content: Form(
          key: form,
          child: TextFormField(
            autofocus: true,
            maxLength: maxLength,
            initialValue: initial,
            decoration: InputDecoration(
              labelText: label,
              helperText: helper,
              helperMaxLines: 3,
            ),
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (v) => (v ?? '').trim().isEmpty
                ? ht('hEnter388', [label])
                : validator?.call(v!.trim()),
            onChanged: (v) => value = v,
            onFieldSubmitted: (_) => save(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(sheet),
            child: Text(ht('hCancel393')),
          ),
          FilledButton(
            onPressed: save,
            child: Text(confirmLabel ?? ht('hSave44')),
          ),
        ],
      );
    },
  );
}

/// Standard confirmation dialog for irreversible or destructive actions.
class WowConfirmDialog extends StatelessWidget {
  const WowConfirmDialog({
    required this.title,
    required this.confirmLabel,
    this.message,
    this.content,
    this.cancelLabel,
    this.destructive = false,
    this.discardLabel,
    this.selectableMessage = false,
    this.confirmEnabled = true,
    this.scrollable = true,
    super.key,
  }) : assert(message == null || content == null);

  final String title;
  final String? message;
  final Widget? content;
  final String confirmLabel;
  final String? cancelLabel;
  final bool destructive;

  /// When supplied, cancel returns null, discard returns false and save true.
  final String? discardLabel;
  final bool selectableMessage;
  final bool confirmEnabled;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    final body = message == null || message!.isEmpty
        ? null
        : selectableMessage
        ? SelectableText(message!)
        : Text(message!);
    return AlertDialog(
      scrollable: scrollable,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(WowDesignTokens.dialogRadius),
      ),
      title: Text(title),
      content: content ?? body,
      actions: [
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop(discardLabel == null ? false : null),
          child: Text(cancelLabel ?? ht('hCancel393')),
        ),
        if (discardLabel case final label?)
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(label),
          ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: tokens.danger,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                )
              : null,
          onPressed: confirmEnabled
              ? () => Navigator.of(context).pop(true)
              : null,
          child: Text(confirmLabel),
        ),
      ],
    );
  }
}

/// Presents a [WowConfirmDialog] and returns whether the user confirmed.
Future<bool> showWowConfirmDialog({
  required BuildContext context,
  required String title,
  required String confirmLabel,
  String? message,
  Widget? content,
  String? cancelLabel,
  bool destructive = false,
  bool selectableMessage = false,
  bool confirmEnabled = true,
  bool scrollable = true,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => WowConfirmDialog(
        title: title,
        message: message,
        content: content,
        confirmLabel: confirmLabel,
        cancelLabel: cancelLabel,
        destructive: destructive,
        selectableMessage: selectableMessage,
        confirmEnabled: confirmEnabled,
        scrollable: scrollable,
      ),
    ) ??
    false;
