import 'package:wowgallery/core/host_strings.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/widget_previews.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'package:wowgallery/core/design_tokens.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/features/source_host/gallery_detail_layout.dart';
import 'package:wowgallery/shared/widgets/gallery_card_view.dart';
import 'package:wowgallery/shared/widgets/gallery_panels.dart';
import 'package:wowgallery/shared/widgets/gallery_source_label.dart';
import 'package:wowgallery/shared/widgets/wow_components.dart';
import 'earth_preview_image.dart';

@Preview(group: 'WowGallery', name: 'B 站浏览样板', size: Size(1140, 664))
Widget bilibiliBrowsePreview() => const _BrowsePreview();

class _BrowsePreview extends StatefulWidget {
  const _BrowsePreview();

  @override
  State<_BrowsePreview> createState() => _BrowsePreviewState();
}

class _BrowsePreviewState extends State<_BrowsePreview> {
  bool _dark = false;
  bool _loading = true;
  static const _title = '从太空看地球的蓝色边界';
  static final _cover = MemoryImage(base64Decode(earthPreviewJpeg));
  static final _work = SourceWork.fromJson('preview.bilibili', {
    'id': 'earth',
    'title': _title,
  });

  Widget _poster({bool playing = false, bool loading = false}) => AspectRatio(
    aspectRatio: 16 / 9,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(WowDesignTokens.sheetRadius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Color(0xFF080F1B)),
          Image(image: _cover, fit: BoxFit.contain),
          if (loading) const GalleryProgress(),
          if (playing && !loading)
            const Center(
              child: CircleAvatar(
                backgroundColor: Colors.black54,
                foregroundColor: Colors.white,
                child: Icon(Icons.play_arrow_rounded),
              ),
            ),
          const Positioned(
            right: 8,
            bottom: 8,
            child: ColoredBox(
              color: Colors.black87,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                child: Text('06:42', style: TextStyle(color: Colors.white)),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _browse() => ListView(
    padding: const EdgeInsets.all(WowDesignTokens.space12),
    children: [
      GalleryCardView(
        settings: const {'layout': 'grid'},
        media: _poster(),
        title: _title,
        pageCount: 2,
        creatorName: '星图观察室',
        sourceBadge: const GallerySourceLabel(
          'B 站',
          foreground: Color(0xFF882545),
          background: Color(0xFFFFDBE5),
        ),
        onLongPress: () => setState(() => _loading = false),
      ),
      const SizedBox(height: WowDesignTokens.space12),
      const GalleryPanel(
        child: Padding(
          padding: EdgeInsets.all(WowDesignTokens.space12),
          child: WowAsyncSection(
            empty: true,
            emptyMessage: '暂无更多作品',
            child: SizedBox.shrink(),
          ),
        ),
      ),
    ],
  );

  Widget _preview() => ListView(
    padding: const EdgeInsets.all(WowDesignTokens.space12),
    children: [
      _poster(loading: _loading, playing: true),
      const SizedBox(height: 4),
      GalleryPanel(
        child: Padding(
          padding: const EdgeInsets.all(WowDesignTokens.space8),
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 4,
            children: [
              IconButton(
                tooltip: _loading ? '查看封面' : '查看加载状态',
                onPressed: () => setState(() => _loading = !_loading),
                icon: Icon(_loading ? Icons.image_outlined : Icons.replay),
              ),
              const IconButton(
                tooltip: '上一分 P',
                onPressed: null,
                icon: Icon(Icons.chevron_left),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 14, horizontal: 4),
                child: Text('1 / 2'),
              ),
              const IconButton(
                tooltip: '下一分 P',
                onPressed: null,
                icon: Icon(Icons.chevron_right),
              ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _information() => ListView(
    padding: const EdgeInsets.all(WowDesignTokens.space12),
    children: [
      const WowSectionHeader(title: _title, subtitle: '星图观察室 · 2 个分 P'),
      const SizedBox(height: WowDesignTokens.space12),
      const Text('从轨道视角辨认云带、海岸线，以及一天中不断移动的日夜交界。'),
      const SizedBox(height: WowDesignTokens.space12),
      const Divider(height: 1),
      const Wrap(
        spacing: 4,
        children: [
          TextButton(onPressed: null, child: Text('点赞')),
          TextButton(onPressed: null, child: Text('视频收藏夹')),
          TextButton(onPressed: null, child: Text('稍后再看')),
        ],
      ),
    ],
  );

  Widget _comments() => Column(
    children: [
      Expanded(
        child: ListView(
          padding: const EdgeInsets.all(WowDesignTokens.space12),
          children: const [
            GalleryCommentCard(
              avatar: CircleAvatar(child: Icon(Icons.person_outline)),
              author: Text('轨道漫游者'),
              body: Text('左下方那段云带的层次好清晰。'),
              actions: Icon(Icons.more_horiz),
            ),
            SizedBox(height: WowDesignTokens.space8),
            GalleryCommentCard(
              avatar: CircleAvatar(child: Icon(Icons.person_outline)),
              author: Text('地理课代表'),
              body: Text('从日夜交界看，云层和海岸线的区别更明显。'),
              actions: Icon(Icons.more_horiz),
            ),
          ],
        ),
      ),
      const GalleryPanel(
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(decoration: InputDecoration(hintText: '写评论')),
              ),
              IconButton(
                tooltip: '发送评论',
                onPressed: null,
                icon: Icon(Icons.send),
              ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _detail(int initialTab) => DefaultTabController(
    length: 2,
    initialIndex: initialTab,
    child: GalleryDetailLayout(
      work: _work,
      media: _poster(playing: true),
      information: const [],
      panel: GalleryDetailPanel(
        header: const TabBar(
          tabs: [
            Tab(text: '作品'),
            Tab(text: '评论'),
          ],
        ),
        body: TabBarView(children: [_information(), _comments()]),
      ),
    ),
  );

  Widget _screen(String label, Widget child) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(
            left: WowDesignTokens.space4,
            bottom: WowDesignTokens.space8,
          ),
          child: Text(label),
        ),
        Expanded(child: GalleryPanel(child: child)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Theme(
    data: _dark ? buildDarkTheme() : buildLightTheme(),
    child: Scaffold(
      appBar: AppBar(
        title: const Text('B 站浏览样板'),
        actions: [
          IconButton(
            tooltip: _dark ? '浅色主题' : '深色主题',
            onPressed: () => setState(() => _dark = !_dark),
            icon: Icon(
              _dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            ),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(WowDesignTokens.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Row(
                children: [
                  _screen('浏览卡片', _browse()),
                  const SizedBox(width: WowDesignTokens.space12),
                  _screen('长按预览', _preview()),
                  const SizedBox(width: WowDesignTokens.space12),
                  _screen('作品详情', _detail(0)),
                  const SizedBox(width: WowDesignTokens.space12),
                  _screen('评论', _detail(1)),
                ],
              ),
            ),
            const SizedBox(height: WowDesignTokens.space8),
            const Text('预览图片来自 NASA / Apollo 17 · AS17-148-22727'),
          ],
        ),
      ),
    ),
  );
}

class WowSectionHeader extends StatelessWidget {
  const WowSectionHeader({
    required this.title,
    this.subtitle,
    this.trailing,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              if (subtitle?.trim().isNotEmpty == true) ...[
                const SizedBox(height: WowDesignTokens.space4),
                Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: WowDesignTokens.space8),
          trailing!,
        ],
      ],
    );
  }
}
