part of 'gallery_video.dart';

extension _ListeningPanels on _Listening {
  Future<void> _sheet(
    BuildContext context,
    _GalleryVideoState? owner,
    Widget Function(BuildContext) build,
  ) async {
    if (owner != null) {
      if (!owner.mounted || !owner._ownsPlayback) return;
      observe(owner);
      owner._controlsPopup = true;
      owner.widget.onPopupChanged?.call(true);
    }
    if (owner == null) windows.showPanel(true);
    try {
      await showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheet) => SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheet).height * .78,
            ),
            child: ListenableBuilder(
              listenable: this,
              builder: (context, _) => build(context),
            ),
          ),
        ),
      );
    } finally {
      if (owner == null) windows.showPanel(false);
      if (owner != null && owner.mounted) {
        owner._controlsPopup = false;
        owner.widget.onPopupChanged?.call(false);
        owner._changed();
      }
    }
  }

  Future<void> showSleep(
    BuildContext context,
    _GalleryVideoState? owner,
  ) async {
    if (owner != null && player != null && player != owner._player) return;
    var minutes = 20, episodes = 2;
    await _sheet(
      context,
      owner,
      (sheet) => StatefulBuilder(
        builder: (context, refresh) {
          void select(VoidCallback action) {
            if (!current) return;
            action();
            resetTimer();
            Navigator.pop(sheet);
          }

          Widget count(
            String name,
            int value,
            int max,
            ValueChanged<int> update,
          ) => Row(
            children: [
              IconButton(
                tooltip: '减少',
                onPressed: value > 1
                    ? () => refresh(() => update(value - 1))
                    : null,
                icon: const Icon(Icons.remove_circle_outline),
              ),
              Expanded(
                child: TextButton(
                  onPressed: () => select(
                    () => max == 20
                        ? sleep.setEpisodes(value)
                        : sleep.setMinutes(value),
                  ),
                  child: Text(name, textAlign: TextAlign.center),
                ),
              ),
              IconButton(
                tooltip: '增加',
                onPressed: value < max
                    ? () => refresh(() => update(value + 1))
                    : null,
                icon: const Icon(Icons.add_circle_outline),
              ),
            ],
          );
          return ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              Text('定时停播', style: Theme.of(context).textTheme.titleLarge),
              Text(sleepLabel ?? '按实际时间计算，暂停和缓冲也计时'),
              if (sleep.active)
                Wrap(
                  children: [
                    if (sleep.remaining != null)
                      TextButton(
                        onPressed: () => select(sleep.addTen),
                        child: const Text('加 10 分钟'),
                      ),
                    TextButton(
                      onPressed: () => select(sleep.cancel),
                      child: const Text('取消定时'),
                    ),
                  ],
                ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  for (final m in [15, 30, 45, 60, 90])
                    ActionChip(
                      label: Text('$m 分钟'),
                      onPressed: () => select(() => sleep.setMinutes(m)),
                    ),
                ],
              ),
              count('自定义 $minutes 分钟', minutes, 240, (n) => minutes = n),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.stop_circle_outlined),
                title: const Text('本集结束暂停'),
                onTap: () => select(() => sleep.setEpisodes(1, thisItem: true)),
              ),
              if (entries.length > 1) ...[
                count(
                  '再播 $episodes 集（含当前集）',
                  episodes,
                  20,
                  (n) => episodes = n,
                ),
                const Text('按集计时会暂时跳过单项循环和播完暂停，到队尾停止。'),
              ],
            ],
          );
        },
      ),
    );
  }

  Future<void> showQueue(
    BuildContext context,
    _GalleryVideoState? owner,
  ) async {
    _Entry? selected;
    var openSleep = false;
    await _sheet(
      context,
      owner,
      (sheet) => StatefulBuilder(
        builder: (context, refresh) {
          if (!current) return const ListTile(title: Text('请先播放视频'));
          final list = entries;
          final active = unit;
          final canEdit = inTemporary;
          final w = owner?.widget.work ?? work!;
          final id = owner?._player?.reference.id ?? player!.reference.id;
          final candidate = (w.instanceId, w.id, id);
          final contains = temporary.any((e) => e.key == candidate);
          void add() {
            if (owner != null && !owner.mounted) return;
            if (temporary.isEmpty && key != candidate) {
              temporary.add((
                key: key!,
                title: work!.title,
                session: _session!,
              ));
            }
            if (!temporary.any((e) => e.key == candidate)) {
              temporary.add((
                key: candidate,
                title: w.title,
                session: registry!.browseSessionContext(w.instanceId),
              ));
            }
            if (sleep.episodes != null) {
              sleep.cancel();
              resetTimer();
            }
            refresh(orderer.reset);
          }

          return ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              Text(
                canEdit
                    ? '临时队列'
                    : inCollection
                    ? '合集 · 已加载 ${list.length} 集'
                    : '播放队列',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Wrap(
                spacing: 6,
                children: [
                  for (final e in const {
                    'forward': '正序',
                    'reverse': '倒序',
                    'shuffle': '随机',
                  }.entries)
                    ChoiceChip(
                      label: Text(e.value),
                      selected: order == e.key,
                      onSelected: (_) => refresh(() {
                        order = e.key;
                        orderer.reset();
                      }),
                    ),
                ],
              ),
              Wrap(
                spacing: 6,
                children: [
                  for (final e in const {
                    'next': '末尾停止',
                    'repeatAll': '列表循环',
                    'loop': '单项循环',
                    'pause': '本项播完暂停',
                  }.entries)
                    ChoiceChip(
                      label: Text(e.value),
                      selected: end == e.key,
                      onSelected: (_) => refresh(() => end = e.key),
                    ),
                ],
              ),
              Wrap(
                children: [
                  if (!contains)
                    TextButton.icon(
                      onPressed: add,
                      icon: const Icon(Icons.add),
                      label: const Text('加入临时队列'),
                    ),
                  TextButton(
                    onPressed: () async {
                      final settings = VideoState(registry!.store.preferences);
                      final instance = work!.instanceId;
                      await settings.set(instance, 'playOrder', order);
                      await settings.set(instance, 'endAction', end);
                      if (context.mounted) showWowToast(context, '已设为此来源默认值');
                    },
                    child: const Text('设为默认'),
                  ),
                  if (windows._mini != null)
                    TextButton(
                      onPressed: () {
                        windows.togglePresentation();
                        Navigator.pop(sheet);
                      },
                      child: Text(windows._bar ? '切换到小窗' : '收成播放栏'),
                    ),
                  TextButton(
                    onPressed: () {
                      openSleep = true;
                      Navigator.pop(sheet);
                    },
                    child: Text(sleepLabel ?? '定时停播'),
                  ),
                ],
              ),
              const Divider(),
              ReorderableListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                itemCount: list.length,
                onReorderItem: (from, to) {
                  if (!canEdit || !current) return;
                  refresh(() {
                    temporary.insert(to, temporary.removeAt(from));
                    orderer.reset();
                  });
                },
                itemBuilder: (context, index) {
                  final entry = list[index];
                  final playing = active == entry.key;
                  final available =
                      entry.session ==
                      registry!.browseSessionContext(entry.key.$1);
                  return ListTile(
                    key: ValueKey(entry.key),
                    selected: playing,
                    enabled: available,
                    contentPadding: EdgeInsets.zero,
                    leading: canEdit
                        ? ReorderableDragStartListener(
                            index: index,
                            child: const SizedBox.square(
                              dimension: 48,
                              child: Icon(Icons.drag_handle),
                            ),
                          )
                        : Icon(
                            playing
                                ? Icons.equalizer
                                : Icons.play_arrow_outlined,
                          ),
                    title: Text(
                      available ? entry.title : '条目已失效',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: !canEdit || playing
                        ? null
                        : IconButton(
                            tooltip: '移除',
                            onPressed: () => refresh(() {
                              temporary.remove(entry);
                              orderer.reset();
                            }),
                            icon: const Icon(Icons.remove_circle_outline),
                          ),
                    onTap: () {
                      if (!playing) selected = entry;
                      Navigator.pop(sheet);
                    },
                  );
                },
              ),
              if (canEdit)
                TextButton(
                  onPressed: () => refresh(() {
                    temporary.clear();
                    orderer.reset();
                    if (sleep.episodes != null) {
                      sleep.cancel();
                      resetTimer();
                    }
                  }),
                  child: const Text('清空临时队列并继续当前播放'),
                ),
            ],
          );
        },
      ),
    );
    if (!context.mounted || !current) return;
    if (openSleep) await showSleep(context, owner);
    if (selected != null) playEntry(selected!);
  }
}
