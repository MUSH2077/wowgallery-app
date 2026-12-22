import 'dart:async';
import 'dart:io';

import '../../../scripts/dev_execution/resource_queue.dart';

Future<void> main(List<String> args) async {
  final queue = ResourceQueue(Directory(args[0]));
  final lease = await queue.acquire({args[1]}, label: args[2]);
  await File(
    '${args[0]}/${args[2]}.granted',
  ).writeAsString(lease.id, flush: true);
  while (!await File('${args[0]}/${args[2]}.release').exists()) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  await lease.release();
}
