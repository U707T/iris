import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:iris/hooks/player/use_media_kit_player.dart';
import 'package:iris/models/store/player_ui_state.dart';
import 'package:iris/utils/window_state.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  test('显示宽高比同时考虑非方形像素、视频方向与用户旋转', () {
    const params = VideoParams(w: 720, h: 480, dw: 854, dh: 480, rotate: 90);
    expect(playbackDisplaySize(params, RotateMode.none), const Size(480, 854));
    expect(
      playbackDisplaySize(params, RotateMode.rotate270),
      const Size(854, 480),
    );
    expect(playbackDisplaySize(params, RotateMode.flipH), const Size(480, 854));
  });

  test('窗口记忆的边界值', () {
    expect(windowBoundsFromState(const [0, 0, 0, 0]), isNull);
    expect(windowBoundsFromState(const [double.nan, 0, 800, 600]), isNull);
    expect(windowBoundsFromState(null), isNull);
    expect(windowBoundsFromState(const []), isNull);
    expect(windowBoundsFromState(const [1, 2, 3]), isNull);
    expect(
      windowBoundsFromState(const [10, 20, 800, 600]),
      const Rect.fromLTWH(10, 20, 800, 600),
    );
  });

  test('窗口只有底部露在屏内时视为不可见（无标题栏可拖）', () {
    const frame = Rect.fromLTWH(0, 0, 1920, 1040);
    const fullWindow = Rect.fromLTWH(100, 50, 1200, 800);
    const bottomOnly = Rect.fromLTWH(100, 1000, 1200, 200);
    expect(isWindowVisibleInFrame(fullWindow, frame), isTrue);
    expect(
      isWindowVisibleInFrame(bottomOnly, frame),
      isFalse,
    );
  });
}
