/// 桌面端的音量步进。
///
/// 手机上音量有系统音量键、也有画面右侧上下滑，1% 一格无所谓；
/// PC 没有那种连续手势 —— 方向键和滚轮就是唯一"旋钮"。以前方向键一次
/// 1%（从 0 到 100 要按一百下）、滚轮一格固定 2%，都像是坏了。这里把
/// 桌面端的步进统一放在一处：方向键、滚轮、音量面板读到的是同一套规则。
library;

/// 桌面端方向键一次的音量步进。
const int kDesktopVolumeKeyStep = 5;

/// 按住 Shift 的方向键：微调（与手机上的 1% 一致）。
const int kFineVolumeKeyStep = 1;

/// 手机 / 未知平台的方向键步进（保持原行为）。
const int kDefaultVolumeKeyStep = 1;

/// 滚轮调音量：把 `scrollDelta.dy` 换算成百分比步进。
///
/// 为什么是**有状态**的累加器而不是"一格事件 = 固定值"：
///
/// - Windows 普通滚轮一格约 100~120，直接按位移折算就是一格 4%；
/// - 高精度触控板 / 精密滚轮一次只给几像素、而且一秒几十次事件。
///   若每个事件都至少走 1%，轻轻一划就会把音量拉到底。
///
/// 所以按累计位移走：攒够 [pixelsPerPercent] 才算一格，单次事件最多走
/// [maxStepPerEvent] 步（防止一次巨大的合成事件把音量打到底）。
class VolumeWheelStepper {
  /// 累计多少逻辑像素算 1%
  static const double pixelsPerPercent = 25.0;

  /// 单次事件最多应用的步进（巨大合成事件的上限）
  static const int maxStepPerEvent = 10;

  double _accumulator = 0;

  /// 本次事件应该应用的步进：正数 = 调大，负数 = 调小，0 = 还不够一格。
  int stepFor(double dy) {
    if (dy == 0) return 0;
    // 换向以本次事件为准：不让反方向的余量先把这一下抵掉
    if (_accumulator != 0 && _accumulator.sign != dy.sign) _accumulator = 0;
    _accumulator += dy;

    var step = (_accumulator.abs() / pixelsPerPercent).floor();
    if (step <= 0) return 0;
    if (step > maxStepPerEvent) step = maxStepPerEvent;
    _accumulator = 0;
    // 向上滚（dy < 0）= 调大
    return dy < 0 ? step : -step;
  }

  /// 清掉未满一格的余量（例如换了一次手势）
  void reset() => _accumulator = 0;
}
