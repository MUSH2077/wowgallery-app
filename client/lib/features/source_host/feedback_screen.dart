import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/design_tokens.dart';
import '../../core/host_diagnostics.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_toast.dart';
import 'diagnostics_settings.dart';
import 'settings_template.dart';
import 'source_widgets.dart';

const kFeedbackRepo = 'MUSH2077/wowgallery-app';
const kFeedbackEmail = 'wsy135790@foxmail.com';
const kAuthorGithubUrl = 'https://github.com/MUSH2077';
const kRepoGithubUrl = 'https://github.com/$kFeedbackRepo';
const kIssuesGithubUrl = 'https://github.com/$kFeedbackRepo/issues';
const kIssuesApiUrl = 'https://api.github.com/repos/$kFeedbackRepo/issues';

@immutable
class GithubIssueItem {
  const GithubIssueItem({
    required this.number,
    required this.title,
    required this.state,
    required this.htmlUrl,
    required this.updatedAt,
    this.labels = const [],
    this.author = '',
    this.comments = 0,
  });

  final int number;
  final String title;
  final String state;
  final String htmlUrl;
  final DateTime? updatedAt;
  final List<String> labels;
  final String author;
  final int comments;

  bool get isOpen => state == 'open';

  static GithubIssueItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    if (raw['pull_request'] != null) return null;
    final number = raw['number'];
    final title = raw['title'];
    final state = raw['state'];
    final htmlUrl = raw['html_url'];
    if (number is! int ||
        title is! String ||
        title.trim().isEmpty ||
        state is! String ||
        htmlUrl is! String ||
        htmlUrl.isEmpty) {
      return null;
    }
    final rawLabels = raw['labels'];
    final labels = <String>[
      if (rawLabels is List)
        for (final entry in rawLabels)
          if (entry is Map &&
              entry['name'] is String &&
              (entry['name'] as String).trim().isNotEmpty)
            (entry['name'] as String).trim(),
    ];
    final user = raw['user'];
    final author = user is Map && user['login'] is String
        ? (user['login'] as String).trim()
        : '';
    final comments = raw['comments'] is int ? raw['comments'] as int : 0;
    return GithubIssueItem(
      number: number,
      title: title.trim(),
      state: state,
      htmlUrl: htmlUrl,
      updatedAt: DateTime.tryParse('${raw['updated_at'] ?? ''}'),
      labels: labels,
      author: author,
      comments: comments,
    );
  }
}

class FeedbackScreen extends ConsumerStatefulWidget {
  const FeedbackScreen({this.issueFetcher, super.key});

  final Future<List<GithubIssueItem>> Function(String state)? issueFetcher;

  @override
  ConsumerState<FeedbackScreen> createState() => _FeedbackScreenState();
}

enum _FeedbackCategory {
  bug('bug', 'Bug 报告', 'Bug Report'),
  feature('enhancement', '功能建议', 'Feature Request'),
  plugin('plugin', '插件适配', 'Plugin Support'),
  ux('ux', '体验优化', 'UX Polish');

  const _FeedbackCategory(this.label, this.zh, this.en);
  final String label;
  final String zh;
  final String en;
  String text(bool isZh) => isZh ? zh : en;
}

class _FeedbackScreenState extends ConsumerState<FeedbackScreen> {
  final _titleController = TextEditingController();
  final _bodyController = TextEditingController();
  final _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 12),
      headers: const {'Accept': 'application/vnd.github+json'},
    ),
  );

  _FeedbackCategory _category = _FeedbackCategory.bug;
  bool _includeDiagnostics = true;
  bool _exportingLog = false;

  String _issueFilter = 'open';
  bool _issuesLoading = false;
  Object? _issuesError;
  List<GithubIssueItem> _issues = const [];
  int _issueRequestToken = 0;

  bool get _isZh => HostStrings.locale.languageCode == 'zh';

  @override
  void initState() {
    super.initState();
    unawaited(_loadIssues());
  }

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    _dio.close();
    super.dispose();
  }

  Future<List<GithubIssueItem>> _defaultFetchIssues(String state) async {
    final response = await _dio.get<Object?>(
      kIssuesApiUrl,
      queryParameters: {'state': state, 'per_page': 20, 'sort': 'updated'},
    );
    final data = response.data;
    if (data is! List) {
      throw const FormatException('Invalid GitHub Issues response');
    }
    return [
      for (final raw in data)
        if (GithubIssueItem.fromJson(raw) case final item?) item,
    ];
  }

  Future<void> _loadIssues() async {
    final token = ++_issueRequestToken;
    setState(() {
      _issuesLoading = true;
      _issuesError = null;
    });
    try {
      final fetcher = widget.issueFetcher ?? _defaultFetchIssues;
      final items = await fetcher(_issueFilter);
      if (!mounted || token != _issueRequestToken) return;
      setState(() {
        _issues = items;
        _issuesLoading = false;
      });
    } catch (error) {
      if (!mounted || token != _issueRequestToken) return;
      setState(() {
        _issuesError = error;
        _issuesLoading = false;
      });
    }
  }

  Future<Map<String, String>> _pluginVersions(SourceRegistry? registry) async {
    if (registry == null) return const {};
    final versions = <String, String>{};
    for (final id in registry.packages.pluginIds) {
      try {
        final package = await registry.packages.inspect(id);
        if (package != null) {
          versions[id] = package.manifest.version;
        }
      } catch (_) {}
    }
    return versions;
  }

  Future<String> _buildDiagnosticsPayload(SourceRegistry? registry) async {
    final plugins = await _pluginVersions(registry);
    final report = registry == null
        ? <String, dynamic>{}
        : jsonMap(jsonDecode(registry.diagnostics.export()));
    report['sdk'] = pluginSdkVersion;
    report['platform'] = defaultTargetPlatform.name;
    if (plugins.isNotEmpty) {
      report['plugins'] = plugins;
    }
    return const JsonEncoder.withIndent('  ').convert(report);
  }

  Future<String> _composeFeedbackBody(SourceRegistry? registry) async {
    final body = _bodyController.text.trim();
    final buffer = StringBuffer()
      ..writeln('### ${_category.text(_isZh)}')
      ..writeln()
      ..writeln(
        body.isEmpty
            ? (_isZh ? '（待补充复现步骤或详细说明）' : '(Add steps to reproduce or details)')
            : body,
      );
    if (_includeDiagnostics) {
      final plugins = await _pluginVersions(registry);
      buffer
        ..writeln()
        ..writeln('---')
        ..writeln('### Environment')
        ..writeln('- SDK: `$pluginSdkVersion`')
        ..writeln('- Platform: `${defaultTargetPlatform.name}`');
      if (plugins.isNotEmpty) {
        final pluginList = plugins.entries
            .map((e) => '${e.key}@${e.value}')
            .join(', ');
        buffer.writeln('- Plugins: `$pluginList`');
      }
      final events = registry?.diagnostics.events ?? const <DiagnosticEvent>[];
      buffer.writeln(
        '- Recorded diagnostics: ${events.length} event(s) '
        '(recording ${registry?.diagnostics.enabled == true ? 'ON' : 'OFF'})',
      );
      if (events.isNotEmpty) {
        final recent = events.reversed.take(8).toList().reversed;
        buffer
          ..writeln()
          ..writeln('```text');
        for (final event in recent) {
          buffer.writeln(
            '${event.operation} [${event.phase.name}] '
            '${event.outcome.name} ${event.elapsedMs}ms'
            '${event.errorCode == null ? '' : ' code=${event.errorCode}'}',
          );
        }
        buffer.writeln('```');
      }
    }
    return buffer.toString().trim();
  }

  Future<void> _openExternal(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return;
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched && mounted) {
        showWowToast(
          context,
          _isZh ? '无法打开外部链接，已尝试复制到剪贴板' : 'Could not open link; copied instead',
          tone: WowToastTone.warning,
        );
        await Clipboard.setData(ClipboardData(text: rawUrl));
      }
    } catch (_) {
      if (mounted) {
        await Clipboard.setData(ClipboardData(text: rawUrl));
        if (!mounted) return;
        showWowToast(
          context,
          _isZh ? '无法打开外部链接，已复制到剪贴板' : 'Could not open link; copied instead',
          tone: WowToastTone.warning,
        );
      }
    }
  }

  Future<void> _copyText(String value, {String? message}) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    showWowToast(
      context,
      message ?? (_isZh ? '已复制到剪贴板' : 'Copied to clipboard'),
      tone: WowToastTone.success,
    );
  }

  bool _validateFeedbackInput() {
    if (_titleController.text.trim().isEmpty &&
        _bodyController.text.trim().isEmpty) {
      showWowToast(
        context,
        _isZh ? '请先填写反馈标题或详细描述' : 'Please enter a title or description first',
        tone: WowToastTone.error,
      );
      return false;
    }
    return true;
  }

  Future<void> _submitGithubIssue(SourceRegistry? registry) async {
    if (!_validateFeedbackInput()) return;
    final title = _titleController.text.trim().isEmpty
        ? '[${_category.text(_isZh)}] WowGallery feedback'
        : _titleController.text.trim();
    final fullBody = await _composeFeedbackBody(registry);
    var urlBody = fullBody;
    var truncated = false;
    if (urlBody.length > 3500) {
      urlBody =
          '${urlBody.substring(0, 3400)}\n\n...(truncated, full template copied to clipboard)';
      truncated = true;
      await Clipboard.setData(ClipboardData(text: fullBody));
    }
    final uri = Uri.https('github.com', '/$kFeedbackRepo/issues/new', {
      'title': title,
      'body': urlBody,
      'labels': _category.label,
    });
    if (truncated && mounted) {
      showWowToast(
        context,
        _isZh
            ? '内容较长，完整模板已复制到剪贴板'
            : 'Content is long; full template copied to clipboard',
        tone: WowToastTone.neutral,
      );
    }
    await _openExternal(uri.toString());
  }

  Future<void> _submitEmail(SourceRegistry? registry) async {
    if (!_validateFeedbackInput()) return;
    final subject = _titleController.text.trim().isEmpty
        ? '[WowGallery] ${_category.text(_isZh)}'
        : '[WowGallery] ${_titleController.text.trim()}';
    final body = await _composeFeedbackBody(registry);
    final uri = Uri(
      scheme: 'mailto',
      path: kFeedbackEmail,
      queryParameters: {'subject': subject, 'body': body},
    );
    await _openExternal(uri.toString());
  }

  Future<void> _copyTemplate(SourceRegistry? registry) async {
    final title = _titleController.text.trim();
    final body = await _composeFeedbackBody(registry);
    final full = title.isEmpty ? body : '# $title\n\n$body';
    await _copyText(
      full,
      message: _isZh ? '已复制反馈模板' : 'Feedback template copied',
    );
  }

  Future<void> _exportLog(SourceRegistry registry) async {
    setState(() => _exportingLog = true);
    try {
      final json = await _buildDiagnosticsPayload(registry);
      final saved =
          await const MethodChannel(
            'io.wowgallery.wowgallery/local_storage',
          ).invokeMethod<bool>('exportSettings', {
            'json': json,
            'name': 'wowgallery-feedback-log.json',
          });
      if (mounted && saved == true) {
        showWowToast(
          context,
          _isZh ? '日志已导出' : 'Log exported',
          tone: WowToastTone.success,
        );
      }
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _exportingLog = false);
    }
  }

  String _formatDate(DateTime? date) {
    if (date == null) return '';
    final local = date.toLocal();
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '${local.year}-$m-$d';
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final isZh = _isZh;
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final registry = ref.watch(sourceRegistryProvider).asData?.value;

    return Scaffold(
      appBar: AppBar(title: Text(isZh ? '问题反馈' : 'Feedback & Support')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          WowDesignTokens.space16,
          WowDesignTokens.space12,
          WowDesignTokens.space16,
          WowDesignTokens.space24,
        ),
        children: [
          // 1. In-app feedback composer
          Padding(
            padding: const EdgeInsets.only(
              left: 4,
              bottom: WowDesignTokens.space8,
            ),
            child: Text(
              isZh ? '应用内反馈' : 'In-App Feedback',
              style: theme.textTheme.titleSmall?.copyWith(
                color: tokens.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          WowSurfaceCard(
            margin: const EdgeInsets.only(bottom: WowDesignTokens.space16),
            padding: const EdgeInsets.all(WowDesignTokens.space16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final category in _FeedbackCategory.values)
                      ChoiceChip(
                        label: Text(category.text(isZh)),
                        selected: _category == category,
                        onSelected: (_) => setState(() => _category = category),
                      ),
                  ],
                ),
                const SizedBox(height: WowDesignTokens.space12),
                TextField(
                  key: const ValueKey('feedback-title-field'),
                  controller: _titleController,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: isZh ? '标题' : 'Title',
                    hintText: isZh
                        ? '简要描述遇到的问题或建议'
                        : 'Brief summary of the issue or idea',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: WowDesignTokens.space12),
                TextField(
                  key: const ValueKey('feedback-body-field'),
                  controller: _bodyController,
                  minLines: 3,
                  maxLines: 6,
                  decoration: InputDecoration(
                    labelText: isZh ? '详细描述' : 'Description',
                    hintText: isZh
                        ? '复现步骤、期望结果或相关插件信息'
                        : 'Steps to reproduce, expected behavior, or plugin details',
                    alignLabelWithHint: true,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: WowDesignTokens.space8),
                Material(
                  color: Colors.transparent,
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      isZh
                          ? '附带环境与诊断日志摘要'
                          : 'Attach environment & diagnostics summary',
                      style: theme.textTheme.bodyMedium,
                    ),
                    subtitle: Text(
                      isZh
                          ? '含 SDK 版本、平台、插件版本与脱敏事件'
                          : 'Includes SDK, platform, plugin versions & sanitized events',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                    value: _includeDiagnostics,
                    onChanged: (value) =>
                        setState(() => _includeDiagnostics = value),
                  ),
                ),
                const SizedBox(height: WowDesignTokens.space8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('feedback-submit-github'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 44),
                      ),
                      onPressed: () => unawaited(_submitGithubIssue(registry)),
                      icon: const Icon(Icons.open_in_new_rounded, size: 18),
                      label: Text(
                        isZh ? '提交到 GitHub Issue' : 'Open GitHub Issue',
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('feedback-submit-email'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 44),
                      ),
                      onPressed: () => unawaited(_submitEmail(registry)),
                      icon: const Icon(Icons.mail_outline_rounded, size: 18),
                      label: Text(isZh ? '邮件反馈' : 'Email Feedback'),
                    ),
                    TextButton.icon(
                      key: const ValueKey('feedback-copy-report'),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 44),
                      ),
                      onPressed: () => unawaited(_copyTemplate(registry)),
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: Text(isZh ? '复制反馈模板' : 'Copy Template'),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // 2. Log recording
          if (registry != null)
            ListenableBuilder(
              listenable: registry.diagnostics,
              builder: (context, _) {
                final diag = registry.diagnostics;
                final count = diag.events.length;
                return SettingsGroup(
                  isZh ? '日志录制' : 'Log Recording',
                  children: [
                    Material(
                      color: Colors.transparent,
                      child: SwitchListTile(
                        key: const ValueKey('feedback-log-toggle'),
                        title: Text(isZh ? '开启日志录制' : 'Record diagnostic logs'),
                        subtitle: Text(
                          diag.enabled
                              ? (isZh
                                    ? '正在录制 · 已记录 $count 条事件'
                                    : 'Recording · $count event(s) captured')
                              : (isZh
                                    ? '复现问题前开启，仅记录脱敏操作与耗时，不含账号凭证'
                                    : 'Enable before reproducing; sanitized timing only, no credentials'),
                        ),
                        value: diag.enabled,
                        onChanged: (value) => unawaited(diag.setEnabled(value)),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 40),
                            ),
                            onPressed: () async {
                              final json = await _buildDiagnosticsPayload(
                                registry,
                              );
                              await _copyText(
                                json,
                                message: isZh
                                    ? '已复制日志摘要'
                                    : 'Diagnostics summary copied',
                              );
                            },
                            icon: const Icon(Icons.copy_rounded, size: 16),
                            label: Text(isZh ? '复制日志摘要' : 'Copy Log'),
                          ),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 40),
                            ),
                            onPressed: _exportingLog
                                ? null
                                : () => unawaited(_exportLog(registry)),
                            icon: const Icon(
                              Icons.file_download_outlined,
                              size: 16,
                            ),
                            label: Text(isZh ? '导出日志' : 'Export Log'),
                          ),
                          TextButton(
                            onPressed: count == 0
                                ? null
                                : () {
                                    diag.clear();
                                    showWowToast(
                                      context,
                                      isZh ? '已清空日志' : 'Logs cleared',
                                      tone: WowToastTone.success,
                                    );
                                  },
                            child: Text(isZh ? '清空' : 'Clear'),
                          ),
                        ],
                      ),
                    ),
                    SettingsMenuTile(
                      icon: Icons.developer_mode_outlined,
                      title: isZh ? '查看详细诊断日志' : 'View Detailed Diagnostics',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const DiagnosticsSettings(),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),

          // 3. Development Progress (GitHub Issues)
          SettingsGroup(
            isZh
                ? '开发进度（GitHub Issue）'
                : 'Development Progress (GitHub Issues)',
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final (value, label) in [
                              ('open', isZh ? '进行中' : 'Open'),
                              ('closed', isZh ? '已完成' : 'Closed'),
                              ('all', isZh ? '全部' : 'All'),
                            ])
                              Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  end: 6,
                                ),
                                child: ChoiceChip(
                                  label: Text(label),
                                  selected: _issueFilter == value,
                                  onSelected: (selected) {
                                    if (!selected || _issueFilter == value) {
                                      return;
                                    }
                                    setState(() => _issueFilter = value);
                                    unawaited(_loadIssues());
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: isZh ? '刷新' : 'Refresh',
                      onPressed: _issuesLoading ? null : _loadIssues,
                      icon: const Icon(Icons.refresh_rounded, size: 20),
                    ),
                    IconButton(
                      tooltip: isZh ? '在浏览器打开' : 'Open in browser',
                      onPressed: () =>
                          unawaited(_openExternal(kIssuesGithubUrl)),
                      icon: const Icon(Icons.open_in_new_rounded, size: 20),
                    ),
                  ],
                ),
              ),
              if (_issuesLoading)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(
                    child: SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.2),
                    ),
                  ),
                )
              else if (_issuesError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isZh
                            ? '暂时无法获取 GitHub Issue，请检查网络或前往浏览器查看。'
                            : 'Unable to load GitHub Issues right now. Check your network or open in browser.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.muted,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed: _loadIssues,
                            child: Text(isZh ? '重试' : 'Retry'),
                          ),
                          TextButton.icon(
                            onPressed: () =>
                                unawaited(_openExternal(kIssuesGithubUrl)),
                            icon: const Icon(
                              Icons.open_in_new_rounded,
                              size: 16,
                            ),
                            label: Text(
                              isZh ? '浏览器查看 Issues' : 'View on GitHub',
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                )
              else if (_issues.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    isZh ? '当前筛选下暂无 Issue' : 'No issues match this filter',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.muted,
                    ),
                  ),
                )
              else ...[
                for (final issue in _issues.take(12))
                  Material(
                    color: Colors.transparent,
                    child: ListTile(
                      key: ValueKey('feedback-issue-${issue.number}'),
                      leading: Icon(
                        issue.isOpen
                            ? Icons.adjust_rounded
                            : Icons.check_circle_outline_rounded,
                        size: 20,
                        color: issue.isOpen ? tokens.success : tokens.accent,
                      ),
                      title: Text(
                        '#${issue.number} ${issue.title}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (issue.labels.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4, bottom: 2),
                              child: Wrap(
                                spacing: 4,
                                runSpacing: 4,
                                children: [
                                  for (final label in issue.labels.take(3))
                                    WowStatusBadge(label: label),
                                ],
                              ),
                            ),
                          Text(
                            [
                              if (issue.author.isNotEmpty) issue.author,
                              if (issue.updatedAt != null)
                                _formatDate(issue.updatedAt),
                              if (issue.comments > 0)
                                '${issue.comments} ${isZh ? '评论' : 'comments'}',
                            ].join(' · '),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: tokens.muted,
                            ),
                          ),
                        ],
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => unawaited(_openExternal(issue.htmlUrl)),
                    ),
                  ),
                SettingsMenuTile(
                  icon: Icons.open_in_new_rounded,
                  title: isZh ? '查看全部 GitHub Issues' : 'View All GitHub Issues',
                  onTap: () => unawaited(_openExternal(kIssuesGithubUrl)),
                ),
              ],
            ],
          ),

          // 4. Contact & Author
          SettingsGroup(
            isZh ? '联系我们' : 'Contact & Author',
            children: [
              Material(
                color: Colors.transparent,
                child: ListTile(
                  key: const ValueKey('feedback-contact-email'),
                  leading: const Icon(Icons.mail_outline_rounded),
                  title: Text(isZh ? '联系邮箱' : 'Contact Email'),
                  subtitle: const Text(kFeedbackEmail),
                  trailing: IconButton(
                    key: const ValueKey('feedback-copy-email'),
                    tooltip: isZh ? '复制邮箱' : 'Copy email',
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    onPressed: () => unawaited(
                      _copyText(
                        kFeedbackEmail,
                        message: isZh ? '已复制邮箱地址' : 'Email address copied',
                      ),
                    ),
                  ),
                  onTap: () =>
                      unawaited(_openExternal('mailto:$kFeedbackEmail')),
                ),
              ),
              SettingsMenuTile(
                key: const ValueKey('feedback-author-github'),
                icon: Icons.person_outline_rounded,
                title: isZh ? '作者主页' : 'Author GitHub',
                subtitle: 'github.com/MUSH2077',
                onTap: () => unawaited(_openExternal(kAuthorGithubUrl)),
              ),
              SettingsMenuTile(
                key: const ValueKey('feedback-repo-github'),
                icon: Icons.code_rounded,
                title: isZh ? '开源仓库' : 'GitHub Repository',
                subtitle: 'github.com/$kFeedbackRepo',
                onTap: () => unawaited(_openExternal(kRepoGithubUrl)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
