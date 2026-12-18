part of 'gallery_viewer.dart';

class _ViewerControls {
  _ViewerControls(
    this._registry,
    this._work,
    this._layout,
    this._media,
    this._presentation, {
    required this.commentImages,
    required this.toggleOriginal,
    required this.editCurrentPage,
    required this.canEdit,
    required this.wallpaper,
    required this.webImageSearch,
    required this.imageSearch,
    required this.canImageSearch,
    required this.toggleAnnotations,
    required this.annotationOperation,
    required this.notesBusy,
    required this.active,
  });
  final SourceRegistry _registry;
  final SourceWork _work;
  final _ViewerLayout _layout;
  final _ViewerMediaLoader _media;
  final _ViewerPresentationSession _presentation;
  final VoidCallback toggleOriginal,
      editCurrentPage,
      webImageSearch,
      imageSearch,
      toggleAnnotations;
  final String? annotationOperation;
  final bool notesBusy;
  final bool commentImages;
  final bool Function() active;
  final bool Function() canEdit;
  final Widget? wallpaper;
  final bool Function() canImageSearch;
  bool get _animation => jsonMap(_work.data['animation']).isNotEmpty;
  bool get _image =>
      _work.assets.isNotEmpty &&
      SourceMediaItem.fromJson(_work.assets[_layout.index]).imageSupported;
  bool get _video =>
      _work.assets.isNotEmpty &&
      galleryVideoAvailable(_registry, _work.assets[_layout.index]);
  bool get _editable {
    if (_animation || !_image) return false;
    final mime = '${_work.assets[_layout.index]['mimeType'] ?? ''}'
        .toLowerCase();
    return mime.isEmpty ||
        mime == 'application/octet-stream' ||
        mime == 'image/png' ||
        mime == 'image/jpeg' ||
        mime == 'image/jpg';
  }

  String? get _altText {
    if (!_image || _animation) return null;
    final value = _work.assets[_layout.index]['altText'];
    return value is String && value.trim().isNotEmpty ? value : null;
  }

  /// Floating translucent glass toolbar overlaid on top of the image when
  /// tapped (hidden by default so artwork fills the viewport cleanly).
  ///
  /// Fullscreen is omitted (the canvas is already edge-to-edge), and Save,
  /// Copy, and Share live in the long-press action sheet.
  Widget floatingToolbar(
    BuildContext context, {
    required bool supportsOriginalSwitch,
  }) {
    final visible = _presentation.controls && !_video;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final isThemeBg = _layout.preferences['readerBackground'] == 'theme';
    final fg = _layout.foreground(context);
    final pillFill = isThemeBg
        ? WowDesignTokens.of(context).glassFill
        : const Color(0xCC141418);
    final pillBorder = isThemeBg
        ? WowDesignTokens.of(context).glassBorder
        : Colors.white.withValues(alpha: 0.14);

    final actionButtons = <Widget>[
      if (!commentImages && _editable && canEdit())
        IconButton(
          color: fg,
          tooltip: ht('hImageEditorTitle'),
          icon: const Icon(Icons.edit_outlined),
          onPressed: canEdit() ? editCurrentPage : null,
        ),
      if (wallpaper case final Widget action) action,
      if (!commentImages && !_animation && _image)
        IconButton(
          color: fg,
          tooltip: ht('hImageSearchTitle'),
          icon: const Icon(Icons.search),
          onPressed: canImageSearch() ? imageSearch : null,
        ),
      if (!commentImages && !_animation && _image)
        IconButton(
          color: fg,
          tooltip: ht('hWebSearchTitle'),
          icon: const Icon(Icons.image_search_outlined),
          onPressed: active() ? webImageSearch : null,
        ),
      if (!commentImages && !_animation && _image)
        IconButton(
          color: fg,
          tooltip: ht('hBrowseReaderSettings'),
          icon: const Icon(Icons.tune),
          onPressed: () => _showReadingSettings(context),
        ),
      if (_altText case final String description)
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: fg,
            minimumSize: const Size(48, 48),
          ),
          onPressed: () => _showAltDescription(context, description),
          child: Text('ALT', semanticsLabel: ht('hImageAltDescription')),
        ),
      if (!_animation && _work.assets.length > 1)
        IconButton(
          color: fg,
          tooltip: ht('hBrowseReaderJump'),
          icon: const Icon(Icons.find_in_page_outlined),
          onPressed: () => _jumpPage(context),
        ),
      if (!_animation &&
          _work.assets.isNotEmpty &&
          SourceMediaItem.fromJson(
            _work.assets[_layout.index],
          ).imageSupported &&
          supportsOriginalSwitch)
        IconButton(
          color: fg,
          tooltip: _media.loading.contains(_layout.index)
              ? (_media.quality == 'original'
                    ? ht('hLoadingOriginal651')
                    : ht('hLoadingHighQualityPreview650'))
              : _media.errors.containsKey(_layout.index)
              ? ht('hRetrySelectedQuality662')
              : _media.quality == 'original'
              ? ht('hOriginalTapToReturnToHighQuality607')
              : ht('hViewOriginalImage106'),
          icon: _media.loading.contains(_layout.index)
              ? SizedBox.square(
                  dimension: 22,
                  child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                )
              : Icon(
                  _media.loadedQuality[_layout.index] == 'original'
                      ? Icons.hd
                      : Icons.hd_outlined,
                ),
          onPressed: _media.loading.contains(_layout.index)
              ? null
              : toggleOriginal,
        ),
      if (!commentImages &&
          annotationOperation != null &&
          !_animation &&
          _image)
        IconButton(
          color: fg,
          tooltip: _layout.showAnnotations
              ? ht('hHideImageAnnotations594')
              : ht('hShowImageAnnotations112'),
          icon: Icon(
            _layout.showAnnotations
                ? Icons.subtitles
                : Icons.subtitles_outlined,
          ),
          onPressed: notesBusy ? null : toggleAnnotations,
        ),
      IconButton(
        color: fg,
        tooltip: ht('hCloseViewer223'),
        icon: const Icon(Icons.close),
        onPressed: () => Navigator.maybePop(context),
      ),
    ];

    return Positioned(
      left: WowDesignTokens.space12,
      right: WowDesignTokens.space12,
      bottom: 12 + MediaQuery.viewPaddingOf(context).bottom,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedSlide(
          offset: visible ? Offset.zero : const Offset(0, 0.35),
          duration: reduced ? Duration.zero : WowDesignTokens.fastMotion,
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: visible ? 1 : 0,
            duration: reduced ? Duration.zero : WowDesignTokens.fastMotion,
            child: visible
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!_animation &&
                          _layout.preferences['readerPageNumber'] != false)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(
                              WowDesignTokens.pillRadius,
                            ),
                            child: BackdropFilter(
                              filter: ImageFilter.blur(
                                sigmaX: WowDesignTokens.glassBlur,
                                sigmaY: WowDesignTokens.glassBlur,
                              ),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: pillFill,
                                  borderRadius: BorderRadius.circular(
                                    WowDesignTokens.pillRadius,
                                  ),
                                  border: Border.all(color: pillBorder),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 4,
                                  ),
                                  child: Text(
                                    '${HostStrings.number(_layout.index + 1)}/${HostStrings.number(_work.assets.length)}',
                                    style: TextStyle(
                                      color: fg,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 520),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(
                              WowDesignTokens.pillRadius,
                            ),
                            child: BackdropFilter(
                              filter: ImageFilter.blur(
                                sigmaX: WowDesignTokens.glassBlur,
                                sigmaY: WowDesignTokens.glassBlur,
                              ),
                              child: DecoratedBox(
                                key: const Key('viewer_floating_toolbar'),
                                decoration: BoxDecoration(
                                  color: pillFill,
                                  borderRadius: BorderRadius.circular(
                                    WowDesignTokens.pillRadius,
                                  ),
                                  border: Border.all(color: pillBorder),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.28,
                                      ),
                                      blurRadius: 18,
                                      offset: const Offset(0, 6),
                                    ),
                                  ],
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: actionButtons,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }

  Future<void> _showAltDescription(
    BuildContext context,
    String description,
  ) => showWowFormSheet<void>(
    context: context,
    builder: (sheet) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(sheet).height * .75,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                ht('hImageAltDescription'),
                style: Theme.of(sheet).textTheme.titleLarge,
              ),
            ),
            const SizedBox(height: 16),
            Flexible(
              child: SingleChildScrollView(
                child: SelectableText(
                  description,
                  contextMenuBuilder: (_, editable) =>
                      AdaptiveTextSelectionToolbar.buttonItems(
                        anchors: editable.contextMenuAnchors,
                        buttonItems: [
                          for (final item in editable.contextMenuButtonItems)
                            ContextMenuButtonItem(
                              type: item.type,
                              label: item.label,
                              onPressed: item.onPressed == null
                                  ? null
                                  : () {
                                      if (active()) item.onPressed!();
                                    },
                            ),
                        ],
                      ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () async {
                    if (!active()) return;
                    try {
                      await Clipboard.setData(ClipboardData(text: description));
                      if (sheet.mounted) {
                        showWowToast(sheet, ht('hAltDescriptionCopied'));
                      }
                    } catch (error) {
                      if (sheet.mounted) {
                        showWowToast(
                          sheet,
                          sourceError(error),
                          tone: WowToastTone.error,
                        );
                      }
                    }
                  },
                  child: Text(ht('hCopyAltDescription')),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(sheet),
                  child: Text(ht('hClose222')),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> _showReadingSettings(BuildContext context) =>
      showWowFormSheet<void>(
        context: context,
        builder: (_) => WowFormSheet(
          title: ht('hBrowseReaderSettings'),
          body: SingleChildScrollView(
            child: Column(
              children: [
                if (!staticImageWork(_work))
                  ListTile(subtitle: Text(ht('hBrowseReaderImageOnly'))),
                GalleryDisplayControls(
                  _registry,
                  _work.instanceId,
                  grid: false,
                  fullscreen: true,
                  showMangaReading: isMangaWork(_work),
                  section: GalleryDisplaySection.reading,
                ),
              ],
            ),
          ),
        ),
      );

  Future<void> _jumpPage(BuildContext context) async {
    var page = _layout.index + 1;
    final form = GlobalKey<FormState>();
    final selected = await showDialog<int>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(ht('hBrowseReaderJump')),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: '$page',
            onChanged: (value) => page = int.tryParse(value) ?? 0,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: ht('hBrowseReaderPage'),
              helperText: '1–${HostStrings.number(_work.assets.length)}',
            ),
            validator: (value) =>
                (int.tryParse(value ?? '') ?? 0) >= 1 &&
                    (int.tryParse(value ?? '') ?? 0) <= _work.assets.length
                ? null
                : ht('hBrowseReaderPage'),
            onFieldSubmitted: (_) {
              if (form.currentState!.validate()) {
                Navigator.pop(dialog, page - 1);
              }
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(ht('hCancel393')),
          ),
          TextButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(dialog, page - 1);
              }
            },
            child: Text(ht('hBrowseReaderJump')),
          ),
        ],
      ),
    );
    if (selected != null && active()) {
      if (_layout.continuous) {
        _layout.continuousPages.jump(ReaderAnchor(selected));
      } else if (_layout.pages.hasClients) {
        _layout.pages.jumpToPage(selected);
      }
    }
  }
}
