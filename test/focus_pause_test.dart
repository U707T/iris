import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:iris/models/store/app_state.dart';
import 'package:iris/utils/focus_pause.dart';

/// 桌面端「窗口失焦暂停」的判定规则。
///
/// 失焦只暂停正在播放的内容；画中画、开关关闭、非桌面端都不触发。
/// 聚焦只恢复由失焦策略暂停过的播放，用户自己暂停的内容不能被动开始。
void main() {
  group('shouldPauseOnWindowBlur', () {
    bool pause({
      bool isDesktop = true,
      bool enabled = true,
      bool isPlaying = true,
      bool isInPictureInPicture = false,
    }) => shouldPauseOnWindowBlur(
      isDesktop: isDesktop,
      enabled: enabled,
      isPlaying: isPlaying,
      isInPictureInPicture: isInPictureInPicture,
    );

    test('桌面端开启开关、正在播放且不在画中画 → 暂停', () {
      expect(pause(), isTrue);
    });

    test('非桌面端不触发', () {
      expect(pause(isDesktop: false), isFalse);
    });

    test('开关关闭不触发', () {
      expect(pause(enabled: false), isFalse);
    });

    test('本来就没有在播放时不重复暂停', () {
      expect(pause(isPlaying: false), isFalse);
    });

    test('画中画里不暂停，点别的窗口正是小窗的使用方式', () {
      expect(pause(isInPictureInPicture: true), isFalse);
    });
  });

  group('shouldResumeOnWindowFocus', () {
    test('由失焦策略暂停过 → 聚焦续播', () {
      expect(
        shouldResumeOnWindowFocus(
          isDesktop: true,
          pausedByFocusLoss: true,
          isInPictureInPicture: false,
        ),
        isTrue,
      );
    });

    test('用户自己暂停的不续播', () {
      expect(
        shouldResumeOnWindowFocus(
          isDesktop: true,
          pausedByFocusLoss: false,
          isInPictureInPicture: false,
        ),
        isFalse,
      );
    });

    test('画中画里不自动续播', () {
      expect(
        shouldResumeOnWindowFocus(
          isDesktop: true,
          pausedByFocusLoss: true,
          isInPictureInPicture: true,
        ),
        isFalse,
      );
    });

    test('非桌面端不走这条策略', () {
      expect(
        shouldResumeOnWindowFocus(
          isDesktop: false,
          pausedByFocusLoss: true,
          isInPictureInPicture: false,
        ),
        isFalse,
      );
    });
  });

  test('pauseOnFocusLoss 随 AppState 序列化并回灌', () {
    const state = AppState(pauseOnFocusLoss: true);
    final decoded = AppState.fromJson(
      Map<String, dynamic>.from(jsonDecode(jsonEncode(state.toJson()))),
    );

    expect(decoded.pauseOnFocusLoss, isTrue);
  });

  test('旧版本 JSON 缺 pauseOnFocusLoss 时默认关闭', () {
    expect(AppState.fromJson(const {}).pauseOnFocusLoss, isFalse);
  });
}
