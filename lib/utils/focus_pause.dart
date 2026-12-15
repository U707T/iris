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

/// 进程级的窗口焦点状态。
///
/// 播放器 hooks（例如「装载结束后补播一次」）在启动异步 play 之前需要知道
/// 当前窗口是否失焦、以及是否正被失焦策略自动暂停：否则装载刚结束时的补播
/// 会在失焦状态下把刚暂停的视频又放起来，而失焦暂停状态机又已经记过暂停。
/// 这个状态只描述桌面窗口焦点，不参与持久化。
class WindowFocusState {
  WindowFocusState._();

  static bool _focused = true;
  static bool _pausedByFocusLoss = false;

  /// 窗口当前是否聚焦。窗口尚未收到第一个窗口事件时按聚焦处理。
  static bool get isFocused => _focused;

  /// 当前是否由失焦策略自动暂停；聚焦续播后会立即清除。
  static bool get isPausedByFocusLoss => _pausedByFocusLoss;

  static void setFocused(bool focused) {
    _focused = focused;
  }

  static void setPausedByFocusLoss(bool paused) {
    _pausedByFocusLoss = paused;
  }

  /// 测试夹具重置。
  static void reset() {
    _focused = true;
    _pausedByFocusLoss = false;
  }
}

/// 播放器在「自动开始播放入口」（如装载完成后补播）里是否应该放弃这次
/// 播放：桌面窗口失焦、并且失焦暂停开着时，不要抢在失焦策略之外出声。
bool shouldSkipAutoPlayForFocusLoss({
  required bool isDesktop,
  required bool pauseOnFocusLoss,
}) {
  return isDesktop && pauseOnFocusLoss && !WindowFocusState.isFocused;
}
