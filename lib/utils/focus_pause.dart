/// 桌面端「失焦暂停」：和 PotPlayer 的 "Pause when window loses focus" 同类。
///
/// 只在正在播放、开关打开且不在画中画里时暂停。画中画本身就是为了在点击
/// 别的窗口时继续看，所以失焦不能把小窗冻住。
bool shouldPauseOnWindowBlur({
  required bool isDesktop,
  required bool enabled,
  required bool isPlaying,
  required bool isInPictureInPicture,
}) {
  return isDesktop && enabled && isPlaying && !isInPictureInPicture;
}

/// 窗口重新获得焦点时，只有当初由失焦策略暂停的内容才续播。
///
/// 用户自己暂停的、播放结束后停下的、以及离开期间已经被其它入口重新开始
/// 播放的情况，都不能在这里改动。
bool shouldResumeOnWindowFocus({
  required bool isDesktop,
  required bool pausedByFocusLoss,
  required bool isInPictureInPicture,
}) {
  return isDesktop && pausedByFocusLoss && !isInPictureInPicture;
}
