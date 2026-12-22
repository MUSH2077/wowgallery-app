import 'dart:async';
import 'dart:io';

Future<void> main(List<String> args) async {
  stdout.writeln('driver started');
  if (args.contains('flood')) {
    stdout.add(List.filled(32 * 1024, 65));
    await stdout.flush();
    stderr.add(List.filled(96 * 1024, 66));
    await stderr.flush();
    await Future<void>.delayed(const Duration(minutes: 1));
  }
  if (args.contains('diagnostic')) stderr.writeln('diagnostic stderr');
  if (args.contains('wait')) {
    await Future<void>.delayed(const Duration(minutes: 1));
  }
}
