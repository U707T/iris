import 'package:flutter_test/flutter_test.dart';
import 'package:iris/utils/picture_in_picture.dart';
import 'package:material_ui/material_ui.dart';

/// 桌面画中画位置 / 尺寸记忆（A3）：
/// - 合法记忆原样复用（下次进小窗不再被拽回右下角）；
/// - 缺字段 / 非有限值 / 过小 / 过大一律回退默认位置，不能把窗口放到屏幕外；
/// - 与普通窗口记忆分开存（`AppState.pipBounds`），不污染 `windowBounds`。
void main() {
  test('合法记忆原样返回', () {
    expect(
      pictureInPictureBoundsFromState(const [100, 200, 480, 270]),
      const Rect.fromLTWH(100, 200, 480, 270),
    );
  });

  test('缺字段 / 非有限值返回 null', () {
    expect(pictureInPictureBoundsFromState(null), isNull);
    expect(pictureInPictureBoundsFromState(const [1, 2, 3]), isNull);
    expect(
      pictureInPictureBoundsFromState(const [0, 0, double.nan, 270]),
      isNull,
    );
    expect(
      pictureInPictureBoundsFromState(const [0, 0, 480, double.infinity]),
      isNull,
    );
  });

  test('比最小小窗还小的尺寸返回 null', () {
    expect(pictureInPictureBoundsFromState(const [0, 0, 100, 60]), isNull);
    expect(pictureInPictureBoundsFromState(const [0, 0, 480, 30]), isNull);
  });

  test('不像小窗的尺寸（坏数据 / 全屏被误写）返回 null', () {
    expect(pictureInPictureBoundsFromState(const [0, 0, 8000, 4500]), isNull);
  });

  test('负坐标（副屏在主屏左侧）是合法记忆', () {
    expect(
      pictureInPictureBoundsFromState(const [-1200, 80, 480, 270]),
      const Rect.fromLTWH(-1200, 80, 480, 270),
    );
  });
}
