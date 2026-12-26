import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design_tokens.dart';
import '../../../core/visual_quality_tier.dart';
import '../../../plugins/engine/js_plugin_engine.dart';
import '../../../plugins/plugin_runtime.dart';
import '../../../shared/widgets/motion/wow_motion.dart';
import '../../../shared/widgets/shaders/wow_2d_shaders.dart';
import '../../playback/engine/dual_video_engine_router.dart';
import '../../playback/engine/mpv_sample_playback_screen.dart';
import '../../playback/engine/mpv_video_engine.dart';
import 'surface_controller.dart';
import 'surface_screen.dart';

/// Live interactive acceptance & showcase screen for:
/// 1. Native QuickJS sandbox (`libwowgallery_js.so`) execution & timeout guard
/// 2. 2D GLSL shaders, VisualQualityTier, and FlipLayoutSwitcher motion
/// 3. Declarative Independent Surface (`SurfaceScreen` / `SurfaceRenderer`)
class SurfaceLabScreen extends ConsumerStatefulWidget {
  const SurfaceLabScreen({super.key});

  @override
  ConsumerState<SurfaceLabScreen> createState() => _SurfaceLabScreenState();
}

class _QuickJsCheckState {
  const _QuickJsCheckState({
    required this.running,
    required this.available,
    required this.hasQuickJs,
    this.output,
    this.heapUsedBytes = 0,
    this.heapLimitBytes = kDefaultJsHeapLimitBytes,
    this.elapsedMs = 0,
    this.timeoutGuardPassed = false,
    this.error,
  });

  final bool running;
  final bool available;
  final bool hasQuickJs;
  final String? output;
  final int heapUsedBytes;
  final int heapLimitBytes;
  final int elapsedMs;
  final bool timeoutGuardPassed;
  final String? error;
}

class _SurfaceLabScreenState extends ConsumerState<SurfaceLabScreen> {
  _QuickJsCheckState _qjs = const _QuickJsCheckState(
    running: true,
    available: false,
    hasQuickJs: false,
  );
  bool _mpvRunning = true;
  MpvProbeResult? _mpv;
  FlipViewMode _flipMode = FlipViewMode.grid;

  @override
  void initState() {
    super.initState();
    _runQuickJsProbe();
    _runMpvProbe();
  }

  Future<void> _runMpvProbe() async {
    setState(() {
      _mpvRunning = true;
      _mpv = null;
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final result = await MpvRuntimeProbe.probe();
    if (!mounted) return;
    setState(() {
      _mpvRunning = false;
      _mpv = result;
    });
  }

  Future<void> _runQuickJsProbe() async {
    setState(() {
      _qjs = const _QuickJsCheckState(
        running: true,
        available: false,
        hasQuickJs: false,
      );
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final transport = NativeFfiJsTransport();
    if (!transport.isAvailable) {
      if (!mounted) return;
      setState(() {
        _qjs = const _QuickJsCheckState(
          running: false,
          available: false,
          hasQuickJs: false,
          error: '未加载 libwowgallery_js.so',
        );
      });
      return;
    }

    try {
      final probe = transport.evalExpression(
        'JSON.stringify({engine:"QuickJS",sum:[1,2,3,4,5].reduce((a,b)=>a+b,0),ok:true})',
        memoryLimitBytes: kDefaultJsHeapLimitBytes,
        deadline: const Duration(seconds: 3),
      );
      var timeoutPassed = false;
      try {
        transport.evalExpression(
          'while(true){}',
          memoryLimitBytes: kDefaultJsHeapLimitBytes,
          deadline: const Duration(milliseconds: 120),
        );
      } on PluginExecutionException catch (e) {
        timeoutPassed = e.code == 'timeout';
      }
      if (!mounted) return;
      setState(() {
        _qjs = _QuickJsCheckState(
          running: false,
          available: true,
          hasQuickJs: probe.hasQuickJs,
          output: probe.output,
          heapUsedBytes: probe.heapUsedBytes,
          heapLimitBytes: probe.heapLimitBytes,
          elapsedMs: probe.elapsedMs,
          timeoutGuardPassed: timeoutPassed,
        );
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _qjs = _QuickJsCheckState(
          running: false,
          available: true,
          hasQuickJs: false,
          error: error.toString(),
        );
      });
    }
  }

  Map<String, dynamic> _demoSurfaceSpec({
    required String surfaceId,
    String period = 'day',
  }) {
    if (surfaceId == 'ranking') {
      return {
        'schemaVersion': 1,
        'title': '热门榜单',
        'state': {'period': period},
        'layout': {
          'refreshable': true,
          'body': [
            {
              'type': 'notice_banner',
              'title': '声明式次级页面',
              'message': '由 navigate_surface 跳转渲染，主题与 2D 玻璃材质由宿主统一接管。',
              'tone': 'accent',
            },
            {
              'id': 'ranking_list',
              'type': 'list',
              'items': [
                {
                  'type': 'media_card',
                  'itemId': 'rank-1',
                  'title': 'No.1 · 雾港晨光',
                  'subtitle': 'Atelier A · $period',
                  'badge': 'TOP 1',
                  'onTap': {
                    'type': 'open_detail',
                    'itemId': 'rank-1',
                    'title': '雾港晨光',
                  },
                },
                {
                  'type': 'media_card',
                  'itemId': 'rank-2',
                  'title': 'No.2 · 山巅初晴',
                  'subtitle': 'Studio B · $period',
                  'badge': 'TOP 2',
                  'onTap': {
                    'type': 'open_detail',
                    'itemId': 'rank-2',
                    'title': '山巅初晴',
                  },
                },
              ],
            },
          ],
        },
      };
    }

    return {
      'schemaVersion': 1,
      'title': '声明式发现页',
      'state': {'period': period},
      'layout': {
        'refreshable': true,
        'header': {
          'id': 'period_filter',
          'type': 'filter_bar',
          'stateKey': 'period',
          'selected': period,
          'options': [
            {'value': 'day', 'label': '日榜'},
            {'value': 'week', 'label': '周榜'},
            {'value': 'month', 'label': '月榜'},
          ],
          'onChange': {'type': 'dispatch', 'event': 'change_period'},
        },
        'body': [
          {
            'type': 'section',
            'title': '编辑精选',
            'moreLabel': '查看榜单',
            'moreAction': {
              'type': 'navigate_surface',
              'surfaceId': 'ranking',
              'params': {'period': period},
            },
            'child': {
              'type': 'horizontal_rail',
              'itemAspectRatio': 0.78,
              'items': [
                {
                  'type': 'media_card',
                  'itemId': 'feat-1',
                  'title': '静默档案',
                  'subtitle': 'Featured · $period',
                  'badge': '4K',
                  'onTap': {
                    'type': 'open_detail',
                    'itemId': 'feat-1',
                    'title': '静默档案',
                  },
                },
                {
                  'type': 'media_card',
                  'itemId': 'feat-2',
                  'title': '潮汐声场',
                  'subtitle': 'Audio Lab',
                  'badge': 'FLAC',
                  'onTap': {
                    'type': 'open_detail',
                    'itemId': 'feat-2',
                    'title': '潮汐声场',
                  },
                },
              ],
            },
          },
          {
            'id': 'discover_feed',
            'type': 'masonry_grid',
            'columns': 2,
            'pagination': {
              'cursor': '2',
              'hasMore': true,
              'event': 'load_more',
            },
            'items': [
              {
                'type': 'media_card',
                'itemId': 'work-1',
                'title': '雾港晨光',
                'subtitle': 'Atelier A · $period',
                'cover': {
                  'url': 'https://example.com/1.webp',
                  'aspectRatio': 0.72,
                },
                'badge': 'NEW',
                'onTap': {
                  'type': 'open_detail',
                  'itemId': 'work-1',
                  'title': '雾港晨光',
                },
              },
              {
                'type': 'media_card',
                'itemId': 'work-2',
                'title': '夜行铁道',
                'subtitle': 'Atelier B · $period',
                'cover': {
                  'url': 'https://example.com/2.webp',
                  'aspectRatio': 0.92,
                },
                'onTap': {
                  'type': 'open_detail',
                  'itemId': 'work-2',
                  'title': '夜行铁道',
                },
              },
            ],
          },
        ],
      },
    };
  }

  static const String _jsSurfacePluginSource = r'''
export default function () {
  function buildView(period) {
    return {
      schemaVersion: 1,
      title: 'QuickJS 真实驱动独立界面',
      state: { period: period },
      layout: {
        refreshable: true,
        header: {
          id: 'qjs_period',
          type: 'filter_bar',
          stateKey: 'period',
          selected: period,
          options: [
            { value: 'day', label: '日榜' },
            { value: 'week', label: '周榜' },
            { value: 'month', label: '月榜' }
          ],
          onChange: { type: 'dispatch', event: 'change_period' }
        },
        body: [
          {
            type: 'notice_banner',
            title: '由 libwowgallery_js.so (QuickJS) 实时生成',
            message: '当前界面 ViewSpec JSON 由 js-0.1 插件通过 PluginRuntime → JsPluginEngine 在原生 QuickJS 沙箱内计算返回。',
            tone: 'accent'
          },
          {
            id: 'qjs_feed',
            type: 'masonry_grid',
            columns: 2,
            items: [
              {
                type: 'media_card',
                itemId: 'qjs-1',
                title: 'QuickJS 实时作品 #' + period,
                subtitle: 'js-0.1 · 原生沙箱输出',
                badge: 'JS-0.1',
                onTap: { type: 'open_detail', itemId: 'qjs-1', title: 'QuickJS 实时作品' }
              },
              {
                type: 'media_card',
                itemId: 'qjs-2',
                title: '声明式卡片 B (' + period + ')',
                subtitle: '32 MiB 堆硬限 · 无 DOM',
                badge: 'LIVE',
                onTap: { type: 'open_detail', itemId: 'qjs-2', title: '声明式卡片 B' }
              }
            ]
          }
        ]
      }
    };
  }
  return {
    renderSurface: function (req) {
      var st = (req && req.parameters && req.parameters.state) || {};
      var period = st.period || 'day';
      return buildView(period);
    },
    onAction: function (req) {
      var p = (req && req.parameters) || {};
      if (p.event === 'change_period') {
        var next = (p.payload && p.payload.value) || 'day';
        return { patchState: { period: next }, view: buildView(next) };
      }
      return {};
    }
  };
}
''';

  void _openQuickJsSurface() {
    final tier = effectiveVisualQualityTier(context, ref);
    const runtime = PluginRuntime(deadline: Duration(seconds: 5));
    final controller = SurfaceController(
      surfaceId: 'qjs_home',
      loader:
          ({
            required surfaceId,
            required params,
            required state,
            required cancellation,
          }) async {
            final raw = await runtime.execute(
              runtime: 'js-0.1',
              source: _jsSurfacePluginSource,
              request: {
                'operation': 'renderSurface',
                'parameters': {
                  'surfaceId': surfaceId,
                  'params': params,
                  'state': state,
                },
              },
              host: (_, _) async => <String, dynamic>{},
              cancellation: cancellation,
            );
            return Map<String, dynamic>.from(raw as Map);
          },
      actionInvoker:
          ({
            required surfaceId,
            required event,
            required payload,
            required state,
            required cancellation,
          }) async {
            final raw = await runtime.execute(
              runtime: 'js-0.1',
              source: _jsSurfacePluginSource,
              request: {
                'operation': 'onAction',
                'parameters': {
                  'surfaceId': surfaceId,
                  'event': event,
                  'payload': payload,
                  'state': state,
                },
              },
              host: (_, _) async => <String, dynamic>{},
              cancellation: cancellation,
            );
            return Map<String, dynamic>.from(raw as Map);
          },
    );

    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (routeCtx) => SurfaceScreen(
              controller: controller,
              tier: tier,
              showDiagnostics: true,
              onOpenDetail: (itemId, {mediaType, title}) async {
                if (!routeCtx.mounted) return;
                ScaffoldMessenger.of(routeCtx).showSnackBar(
                  SnackBar(
                    content: Text('QuickJS 插件打开详情：$itemId（${title ?? ''}）'),
                  ),
                );
              },
              onNavigateSurface: (nextSurfaceId, nextParams) async {
                if (!routeCtx.mounted) return;
                ScaffoldMessenger.of(routeCtx).showSnackBar(
                  SnackBar(content: Text('QuickJS 请求跳转界面：$nextSurfaceId')),
                );
              },
            ),
          ),
        )
        .whenComplete(controller.dispose);
  }

  void _openDemoSurface({
    String surfaceId = 'home',
    Map<String, dynamic> params = const {},
  }) {
    final tier = effectiveVisualQualityTier(context, ref);
    final controller = SurfaceController(
      surfaceId: surfaceId,
      initialParams: params,
      loader:
          ({
            required surfaceId,
            required params,
            required state,
            required cancellation,
          }) async {
            final period =
                state['period']?.toString() ??
                params['period']?.toString() ??
                'day';
            return _demoSurfaceSpec(surfaceId: surfaceId, period: period);
          },
      actionInvoker:
          ({
            required surfaceId,
            required event,
            required payload,
            required state,
            required cancellation,
          }) async {
            if (event == 'change_period') {
              final next = payload['value']?.toString() ?? 'day';
              return {
                'patchState': {'period': next},
                'view': _demoSurfaceSpec(surfaceId: surfaceId, period: next),
              };
            }
            if (event == 'load_more') {
              final period = state['period']?.toString() ?? 'day';
              return {
                'appendItems': {
                  'targetId': 'discover_feed',
                  'items': [
                    {
                      'type': 'media_card',
                      'itemId': 'work-3',
                      'title': '海风回廊（第 2 页）',
                      'subtitle': 'Cursor Page 2 · $period',
                      'cover': {
                        'url': 'https://example.com/3.webp',
                        'aspectRatio': 0.85,
                      },
                      'badge': 'P2',
                      'onTap': {
                        'type': 'open_detail',
                        'itemId': 'work-3',
                        'title': '海风回廊（第 2 页）',
                      },
                    },
                  ],
                  'pagination': {'cursor': null, 'hasMore': false},
                },
              };
            }
            return {};
          },
    );

    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (routeCtx) => SurfaceScreen(
              controller: controller,
              tier: tier,
              showDiagnostics: true,
              onOpenDetail: (itemId, {mediaType, title}) async {
                if (!routeCtx.mounted) return;
                ScaffoldMessenger.of(routeCtx).showSnackBar(
                  SnackBar(content: Text('打开详情：$itemId（${title ?? ''}）')),
                );
              },
              onNavigateSurface: (nextSurfaceId, nextParams) async {
                _openDemoSurface(surfaceId: nextSurfaceId, params: nextParams);
              },
            ),
          ),
        )
        .whenComplete(controller.dispose);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final tier = effectiveVisualQualityTier(context, ref);
    final dark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(title: const Text('架构能力实机验收台')),
      body: WowAmbientBackdrop(
        tier: tier,
        colorA: dark
            ? tokens.accent.withValues(alpha: 0.22)
            : tokens.accent.withValues(alpha: 0.14),
        colorB: tokens.canvas,
        colorC: dark
            ? tokens.surface.withValues(alpha: 0.96)
            : tokens.subtle.withValues(alpha: 0.9),
        child: Stack(
          children: [
            ListView(
              padding: wowScrollPadding(
                context,
                const EdgeInsets.fromLTRB(16, 16, 16, 32),
              ),
              children: [
                WowGlassSurface(
                  tier: tier,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '1. QuickJS 原生沙箱 (libwowgallery_js.so)',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      if (_qjs.running)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              SizedBox(width: 10),
                              Text('正在执行真机 QuickJS 探针…'),
                            ],
                          ),
                        )
                      else if (_qjs.error != null)
                        Text(
                          'QuickJS 引擎状态：不可用 (${_qjs.error})',
                          style: TextStyle(color: tokens.danger),
                        )
                      else ...[
                        Text(
                          'QuickJS 引擎状态：${_qjs.hasQuickJs ? "已加载 (真实 QuickJS)" : "仅 ABI 桩"}',
                          style: TextStyle(
                            color: _qjs.hasQuickJs
                                ? tokens.success
                                : tokens.warning,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text('返回结果：${_qjs.output}'),
                        Text(
                          '堆内存：${(_qjs.heapUsedBytes / 1024).toStringAsFixed(1)} KiB / ${(_qjs.heapLimitBytes / (1024 * 1024)).toStringAsFixed(0)} MiB',
                        ),
                        Text('执行耗时：${_qjs.elapsedMs} ms'),
                        Text(
                          '超时熔断测试：${_qjs.timeoutGuardPassed ? "PASS (120ms 硬中断)" : "FAIL"}',
                          style: TextStyle(
                            color: _qjs.timeoutGuardPassed
                                ? tokens.success
                                : tokens.danger,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      FilledButton.tonal(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 48),
                        ),
                        onPressed: _qjs.running ? null : _runQuickJsProbe,
                        child: const Text('重新测试 QuickJS'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                WowGlassSurface(
                  tier: tier,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '2. 2D Shader 与 FLIP 切换',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: () => setState(() {
                              _flipMode = _flipMode == FlipViewMode.grid
                                  ? FlipViewMode.list
                                  : FlipViewMode.grid;
                            }),
                            child: Text(
                              _flipMode == FlipViewMode.grid ? '切至列表' : '切至网格',
                            ),
                          ),
                        ],
                      ),
                      Text(
                        '当前渲染分级：${tier.name}',
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: tokens.muted),
                      ),
                      const SizedBox(height: 10),
                      FlipLayoutSwitcher(
                        mode: _flipMode,
                        child: _flipMode == FlipViewMode.grid
                            ? Row(
                                children: [
                                  Expanded(
                                    child: WowSpringPress(
                                      onTap: () {},
                                      child: WowGlassSurface(
                                        tier: tier,
                                        padding: const EdgeInsets.all(12),
                                        child: const Text('2D 玻璃卡片 A'),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: WowSpringPress(
                                      onTap: () {},
                                      child: WowGlassSurface(
                                        tier: tier,
                                        padding: const EdgeInsets.all(12),
                                        child: const Text('2D 玻璃卡片 B'),
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            : Column(
                                children: [
                                  WowGlassSurface(
                                    tier: tier,
                                    padding: const EdgeInsets.all(12),
                                    child: const Row(
                                      children: [Text('2D 玻璃列表项 A')],
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  WowGlassSurface(
                                    tier: tier,
                                    padding: const EdgeInsets.all(12),
                                    child: const Row(
                                      children: [Text('2D 玻璃列表项 B')],
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                WowGlassSurface(
                  tier: tier,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '3. 数据源声明式独立界面',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '使用宿主 SurfaceController + SurfaceRenderer 原生渲染筛选栏、横滑精选、双列瀑布流、游标分页与次级榜单跳转。',
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: tokens.muted),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(double.infinity, 48),
                        ),
                        onPressed: () => _openDemoSurface(),
                        child: const Text('打开声明式独立界面演示'),
                      ),
                      const SizedBox(height: 8),
                      FilledButton.tonalIcon(
                        key: const ValueKey('open-quickjs-surface-demo'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(double.infinity, 48),
                        ),
                        onPressed: _openQuickJsSurface,
                        icon: const Icon(Icons.javascript_rounded),
                        label: const Text('用真实 QuickJS 运行 js-0.1 独立界面'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                WowGlassSurface(
                  tier: tier,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '4. 视频双引擎与 libmpv 兜底探针 (Media3 + libmpv.so)',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      if (_mpvRunning || _mpv == null)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              SizedBox(width: 10),
                              Text('正在执行真机 libmpv 探针…'),
                            ],
                          ),
                        )
                      else ...[
                        () {
                          final mpv = _mpv!;
                          final router = DualVideoEngineRouter(
                            mpvAvailable: mpv.available,
                          );
                          final mp4Backend = router.selectBackend(
                            VideoRoutingContext(
                              uri: Uri.parse('https://example.com/a.mp4'),
                            ),
                          );
                          final mkvBackend = router.selectBackend(
                            VideoRoutingContext(
                              uri: Uri.parse('https://example.com/a.mkv'),
                            ),
                          );
                          final assBackend = router.selectBackend(
                            VideoRoutingContext(
                              uri: Uri.parse('https://example.com/a.mp4'),
                              subtitleFormats: const ['ass'],
                            ),
                          );
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'libmpv.so 状态：${mpv.available ? "已加载" : "不可用"}（API: ${mpv.apiVersion ?? "未知"}）',
                                style: TextStyle(
                                  color: mpv.available
                                      ? tokens.success
                                      : tokens.danger,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Player 生命周期：${mpv.playerLifecyclePassed ? "PASS" : "FAIL"}（${mpv.elapsedMs} ms）',
                                style: TextStyle(
                                  color: mpv.playerLifecyclePassed
                                      ? tokens.success
                                      : tokens.danger,
                                ),
                              ),
                              if (mpv.error != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  '错误：${mpv.error}',
                                  style: TextStyle(
                                    color: tokens.danger,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 6),
                              Text(
                                '路由 .mp4 → ${mp4Backend.name}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              Text(
                                '路由 .mkv → ${mkvBackend.name}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              Text(
                                '路由 .ass → ${assBackend.name}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          );
                        }(),
                      ],
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          FilledButton.tonal(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 48),
                            ),
                            onPressed: _mpvRunning ? null : _runMpvProbe,
                            child: const Text('重新测试 libmpv'),
                          ),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 48),
                            ),
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      const MpvSamplePlaybackScreen(),
                                ),
                              );
                            },
                            icon: const Icon(Icons.movie_filter_outlined),
                            label: const Text('MKV+ASS 样片回放'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: WowScrollEdgeBlur(
                edge: VerticalDirection.up,
                height: 18,
                tier: tier,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
