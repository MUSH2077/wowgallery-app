import 'package:flutter/material.dart';

import 'core/bootstrap.dart';
import 'plugins/creator_updates.dart';

@pragma('vm:entry-point')
Future<void> creatorUpdateMain() => runCreatorUpdateWorker();

Future<void> main() async {
  runApp(await bootstrapApp());
}
