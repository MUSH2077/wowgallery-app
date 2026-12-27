import 'dart:convert';
import 'dart:io';

import 'resource_queue.dart';

/// Local evidence only. A historical tree match is not deletion authority.
Future<Map<String, Object?>> retentionPreview(Directory repository) async {
  Future<String> git(Directory cwd, List<String> args) async {
    final result = await Process.run(
      'git',
      ['--no-optional-locks', ...args],
      workingDirectory: cwd.path,
      stdoutEncoding: utf8,
    );
    if (result.exitCode != 0) {
      throw StateError('Cannot inspect local Git history');
    }
    return result.stdout as String;
  }

  final queue = await ResourceQueue.forRepository(repository);
  final snapshot = await queue.snapshot();
  final busy = <String>{
    for (final job in [...snapshot.running, ...snapshot.queued])
      ...job.resources,
  };
  final history = const LineSplitter().convert(
    await git(repository, ['log', '--format=%H %T', 'main']),
  );
  final trees = <String, String>{};
  for (final line in history) {
    final parts = line.split(' ');
    trees.putIfAbsent(parts.last, () => parts.first);
  }
  final rows = <Map<String, Object?>>[];
  final worktrees = await git(repository, [
    'worktree',
    'list',
    '--porcelain',
    '-z',
  ]);
  final activeBranches = <String>{};
  for (final entry in worktrees.split('\x00\x00').where((s) => s.isNotEmpty)) {
    final fields = entry.split('\x00');
    String? value(String name) {
      for (final field in fields) {
        if (field.startsWith('$name ')) return field.substring(name.length + 1);
      }
      return null;
    }

    final path = value('worktree')!;
    final branch = value('branch');
    if (branch != null) activeBranches.add(branch);
    final dir = Directory(path);
    final reasons = <String>[];
    final row = <String, Object?>{
      'path': path,
      'branch': branch,
      'head': value('HEAD'),
      'hold': reasons,
    };
    rows.add(row);
    if (branch == 'refs/heads/main') reasons.add('main');
    if (fields.any((v) => v.startsWith('locked') || v.startsWith('prunable'))) {
      reasons.add('registration');
    }
    if (branch == null) reasons.add('detached');
    if (snapshot.paused) reasons.add('paused');
    try {
      if (await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.directory) {
        reasons.add('missing-or-linked');
        continue;
      }
      if (busy.contains(await ResourceQueue.checkoutResource(dir))) {
        reasons.add('busy');
        continue;
      }
      final hash = (await git(dir, ['rev-parse', 'HEAD^{tree}'])).trim();
      row['identicalTreeOnMain'] = trees[hash];
      if (!trees.containsKey(hash)) reasons.add('no-tree-match');
      if ((await git(dir, [
        'status',
        '--porcelain',
        '-z',
        '--untracked-files=normal',
      ])).isNotEmpty) {
        reasons.add('local-changes');
      }
      final build = Directory('$path/client/build');
      if (await FileSystemEntity.type('$path/client', followLinks: false) ==
              FileSystemEntityType.link ||
          await FileSystemEntity.type(build.path, followLinks: false) ==
              FileSystemEntityType.link) {
        reasons.add('linked-build');
        continue;
      }
      var bytes = 0, apks = 0;
      if (await build.exists()) {
        await for (final file in build.list(
          recursive: true,
          followLinks: false,
        )) {
          if (file is Link && !reasons.contains('linked-build')) {
            reasons.add('linked-build');
          }
          if (file is File) {
            bytes += await file.length();
            if (file.path.toLowerCase().endsWith('.apk')) apks++;
          }
        }
      }
      row['logicalBuildBytes'] = bytes;
      row['buildApks'] = apks;
      if (apks > 0) reasons.add('verify-apk-retention');
      if (await Directory('$path/.qa').exists()) reasons.add('review-evidence');
    } on FileSystemException {
      reasons.add('filesystem-unavailable');
    } on StateError {
      reasons.add('git-unavailable');
    }
  }
  final branches = const LineSplitter().convert(
    await git(repository, [
      'for-each-ref',
      '--format=%(refname) %(objectname) %(tree)',
      'refs/heads',
    ]),
  );
  return {
    'mode': 'review-only',
    'main': history.first.split(' ').first,
    'worktrees': rows,
    'otherBranches': [
      for (final branch in branches)
        if (!activeBranches.contains(branch.split(' ').first))
          {
            'ref': branch.split(' ').first,
            'head': branch.split(' ')[1],
            'identicalTreeOnMain': trees[branch.split(' ').last],
          },
    ],
  };
}
