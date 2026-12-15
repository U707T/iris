import 'package:flutter_test/flutter_test.dart';
import 'package:iris/models/store/app_state.dart';
import 'package:iris/pages/player/overlays/controls_auto_hide.dart';

/// 控制栏 / 迷你进度的默认隐藏延迟：3 秒，观感上比原来的 5 秒更跟手。
void main() {
  test('控制层默认隐藏延迟是 3 秒', () {
    expect(const AppState().controlHideDelaySeconds, 3);

    final autoHide = ControlsAutoHide(
      readControls: () => true,
      writeControls: (_) {},
      readMinimal: () => false,
      writeMinimal: (_) {},
    );
    addTearDown(autoHide.dispose);
    expect(autoHide.delay, const Duration(seconds: 3));
  });
}
