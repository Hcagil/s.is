import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);
  rig.scene('leaving the Questions tab with no questions raises no error', (
    tester,
  ) async {
    rig.load([rig.convItem('c1')]);
    await rig.open(tester);
    await rig.tapTab(tester, 'Talk');
  });
}
