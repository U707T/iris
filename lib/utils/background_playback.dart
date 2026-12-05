import 'package:flutter/widgets.dart' show AppLifecycleState;

/// Android 上切到**真正后台**（`paused`，不是临时失焦 / 画中画）时是否暂停播放。
///
/// 当前产品语义是「只在应用内播放」（审计报告 🟡 方案 A）：锁屏 / 按 Home 后
/// libmpv 仍继续出声，但没有前台服务、媒体通知与音频焦点 —— 用户无法暂停、
/// 通话与导航播报不会让路、后台一段时间还会被系统杀掉。最小修复是在
/// 非画中画的后台里暂停；画中画是例外（系统小窗里画面可见、可操作）。
///
/// `paused` 比 `inactive` 严格：下拉通知栏 / 权限弹窗只是 inactive，不该暂停。
bool shouldPauseOnBackground({
  required bool isAndroid,
  required AppLifecycleState? lifecycle,
  required bool isInPictureInPicture,
  required bool autoPictureInPictureArmed,
}) {
  return isAndroid &&
      lifecycle == AppLifecycleState.paused &&
      !isInPictureInPicture &&
      !autoPictureInPictureArmed;
}

/// 后台被自动暂停后，回到前台是否按原来的播放状态续播。
bool shouldResumeAfterBackground({
  required bool isAndroid,
  required AppLifecycleState? lifecycle,
  required bool pausedByLifecycle,
}) {
  return isAndroid &&
      lifecycle == AppLifecycleState.resumed &&
      pausedByLifecycle;
}
