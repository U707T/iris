import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:iris/utils/window_state.dart';

void main() {
  test('窗口记忆的边界值', () {
    expect(windowBoundsFromState(null), isNull);
    expect(windowBoundsFromState(const []), isNull);
    expect(windowBoundsFromState(const [1, 2, 3]), isNull);
    expect(
      windowBoundsFromState(const [10, 20, 800, 600]),
      const Rect.fromLTWH(10, 20, 800, 600),
    );
  });
}
