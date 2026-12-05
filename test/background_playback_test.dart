import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:iris/utils/background_playback.dart';

/// Android 后台播放语义（审计报告 🟡 方案 A：只在应用内播放）。
/// 画中画与"即将自动进入画中画"是例外，其它真正后台一律暂停。
void main() {
  test('Android paused 且不在画中画 → 暂停', () {
    expect(
      shouldPauseOnBackground(
        isAndroid: true,
        lifecycle: AppLifecycleState.paused,
        isInPictureInPicture: false,
        autoPictureInPictureArmed: false,
      ),
      isTrue,
    );
  });

  test('画中画里不暂停', () {
    expect(
      shouldPauseOnBackground(
        isAndroid: true,
        lifecycle: AppLifecycleState.paused,
        isInPictureInPicture: true,
        autoPictureInPictureArmed: false,
      ),
      isFalse,
    );
  });

  test('离开应用会自动进画中画时不暂停（否则小窗画面是冻住的）', () {
    expect(
      shouldPauseOnBackground(
        isAndroid: true,
        lifecycle: AppLifecycleState.paused,
        isInPictureInPicture: false,
        autoPictureInPictureArmed: true,
      ),
      isFalse,
    );
  });

  test('inactive（下拉通知栏 / 权限弹窗）不暂停', () {
    expect(
      shouldPauseOnBackground(
        isAndroid: true,
        lifecycle: AppLifecycleState.inactive,
        isInPictureInPicture: false,
        autoPictureInPictureArmed: false,
      ),
      isFalse,
    );
  });

  test('桌面端不走这条策略', () {
    expect(
      shouldPauseOnBackground(
        isAndroid: false,
        lifecycle: AppLifecycleState.paused,
        isInPictureInPicture: false,
        autoPictureInPictureArmed: false,
      ),
      isFalse,
    );
  });

  test('只有"被生命周期暂停过"才在回前台时续播', () {
    expect(
      shouldResumeAfterBackground(
        isAndroid: true,
        lifecycle: AppLifecycleState.resumed,
        pausedByLifecycle: true,
      ),
      isTrue,
    );
    expect(
      shouldResumeAfterBackground(
        isAndroid: true,
        lifecycle: AppLifecycleState.resumed,
        pausedByLifecycle: false,
      ),
      isFalse,
    );
    expect(
      shouldResumeAfterBackground(
        isAndroid: true,
        lifecycle: AppLifecycleState.paused,
        pausedByLifecycle: true,
      ),
      isFalse,
    );
  });
}
