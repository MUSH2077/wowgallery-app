import 'package:flutter_test/flutter_test.dart';
import '../../test_driver/support/plugin_boundary_packages.dart';
import '../support/plugin_boundary.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'independent signer exercises unknown IDs, permissions, rollback, isolation and alias bindings',
    () async {
      final input = await signBoundaryPackages();
      final report = await exercisePackages(
        input,
        origin: 'http://127.0.0.1:12345',
      );
      expect(report['ids'], hasLength(5));
      expect(report['stages'], hasLength(9));
    },
  );
}
