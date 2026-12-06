import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:iris/models/store/app_state.dart';

/// A5 音量均衡 / A3 画中画位置记忆都要随设置一起落盘：
/// - 新字段必须出现在 `toJson` 里，回灌后保持原值；
/// - 旧版本 JSON 没有这两个字段时按默认值处理（不需要 schema 迁移）。
void main() {
  test('replayGain / pipBounds 随 AppState 序列化并回灌', () {
    const state = AppState(
      replayGain: true,
      pipBounds: [120, 80, 480, 270],
    );

    final decoded = AppState.fromJson(
      Map<String, dynamic>.from(jsonDecode(jsonEncode(state.toJson()))),
    );

    expect(decoded.replayGain, isTrue);
    expect(decoded.pipBounds, [120.0, 80.0, 480.0, 270.0]);
  });

  test('旧版本 JSON 缺字段时用默认值', () {
    final decoded = AppState.fromJson(const {});

    expect(decoded.replayGain, isFalse);
    expect(decoded.pipBounds, isNull);
  });
}
