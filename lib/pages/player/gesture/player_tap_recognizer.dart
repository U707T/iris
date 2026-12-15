import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

/// 单击 / 双击判定（主窗口与短视频模式共用）。
///
/// ## 为什么不用 Flutter 自带的 Tap + DoubleTap 组合
///
/// 把一个 `TapGestureRecognizer` 和一个 `DoubleTapGestureRecognizer` 放进同一个
/// 竞技场时，单击必须等双击窗口走完才能确认 —— 实测（`flutter_test`：
/// 同时注册两者，单击在 **300ms** 后才触发，即 `kDoubleTapTimeout`；只注册
/// Tap 时 10ms 就触发）。表现就是「点一下画面，小半秒后控制栏才出来」。
///
/// ## 单击什么时候可以「立即」
///
/// 由 [deferSingleTap] 决定（每次求值，可以看当前状态）：
///
/// - 返回 false：指针抬起就**立即**回调 [onTap]。控制栏「唤出」是无损动作，
///   双击时第一下顺带把控制栏叫出来完全可接受 —— YouTube / PotPlayer / mpv
///   都是这样立刻响应的。
/// - 返回 true：等双击窗口结束再确认。用于两类单击：
///   1. 有副作用的单击（短视频的「播放 / 暂停」：立即执行会让双击中间 1/3
///      先暂停再播放，能听见一次多余停顿）；
///   2. 主窗口的「收起控制栏」—— 唤起要快，收起晚 300ms 无感，
///      却换来了「双击快进不会顺手把控制栏收掉」。
///
/// 拖动 / 长按仍由各自的识别器赢走竞技场：位移超过 [kTapSlopDp] 时本识别器主动
/// 弃权；按得够久（≥ 长按识别器的 500ms 窗口）时长按先赢走竞技场，本识别器被
/// 判负 —— 所以这里**不需要**再设一个按压时长上限，设了反而会把 300~500ms 的
/// 「慢一点」吞掉。
///
/// ## 不抢深层控件的点击
///
/// 抬起时**不能**自己 `resolve(accepted)`。竞技场里"先接受者赢"，而同一个
/// 指针上的按钮 / 进度条识别器只在竞技场结算（`sweep`，同一次事件派发结束时）
/// 才拿到裁决 —— 谁先抢跑谁就赢，结果是短视频模式里退出按钮、右侧操作栏、
/// 进度条**全部**收不到点击（点哪儿都变成播放 / 暂停）。这也是
/// "短视频模式无法退出"的根因。
///
/// 现在按 Flutter 自己的约定走：不抢跑，等 `sweep` 裁决；`sweep` 把胜利判给
/// **最先注册**的成员，也就是命中测试里最深的那个 —— 按钮永远优先于画面。
/// 为了在"点的就是画面本身"时仍然赢过同层的手势（拖动 / 长按），
/// `PlayerGestureLayer` 把本识别器排在手势表的第一位。
///
/// 单击"立即"响应不受影响：`sweep` 就发生在抬起事件的派发末尾，同一帧。
///
/// 双击窗口用 `Timer` 而不是用 `PointerEvent.timeStamp` 相减：时间戳在部分平台
/// （以及 `flutter_test` 的合成事件）上是常量或精度很粗，靠减法判窗口会失效；
/// Flutter 官方的 `DoubleTapGestureRecognizer` 也是用计时器控制窗口的。
class PlayerTapGestureRecognizer extends OneSequenceGestureRecognizer {
  PlayerTapGestureRecognizer({
    super.debugOwner,
    super.supportedDevices,
    bool Function(int buttons)? allowedButtonsFilter,
    this._deferSingleTap,
    this.doubleTapWindow = kDoubleTapWindow,
  }) : super(allowedButtonsFilter: allowedButtonsFilter ?? _primaryButtonOnly);

  /// 只认主键。
  ///
  /// `OneSequenceGestureRecognizer` 默认接受**所有**按键：不拦的话，
  /// 桌面端在画面上点右键 / 中键也会被当成"点了一下"（切播放 / 暂停），
  /// 与所有桌面播放器的手感相反。
  static bool _primaryButtonOnly(int buttons) => buttons == kPrimaryButton;

  /// 这次单击是否要推迟到双击窗口结束后再触发（见类说明）。
  /// null = 永不推迟（单击第一时间响应）。
  ///
  /// 识别器只创建一次，判定条件却可能随状态变化（控制栏此刻是显示还是收起），
  /// 所以这里是可写字段：`_wireCallbacks` 每帧把最新的闭包换进来。
  bool Function()? _deferSingleTap;

  /// 当前这次单击是否需要推迟
  bool get deferSingleTap => _deferSingleTap?.call() ?? false;

  set deferSingleTap(bool Function()? value) => _deferSingleTap = value;

  /// 双击窗口（两次抬起的最大间隔）
  final Duration doubleTapWindow;

  /// 单击
  VoidCallback? onTap;

  /// 推迟确认的单击在到期执行时，可以通过 [pendingTapIntent] 读到点击时
  /// 由 [captureTapIntent] 记录的值，而不是执行时重新读取当前状态。
  Object? pendingTapIntent;
  Object? Function()? captureTapIntent;
  Object? _pendingIntent;

  /// 双击（第二下抬起时触发），参数是抬起位置（用于左 / 中 / 右分区判定）
  void Function(Offset globalPosition)? onDoubleTap;

  int? _pointer;
  Offset _downPosition = Offset.zero;

  /// 上一次点击的落点 + 双击窗口计时器
  Offset? _lastTapPosition;
  Timer? _doubleTapTimer;

  /// 推迟中的单击（[deferSingleTap] 时使用）
  Offset? _pendingPosition;
  Timer? _pendingTimer;

  /// 抬起的落点（竞技场裁决可能晚于抬起事件，先把位置存下来）
  Offset? _upPosition;

  /// 竞技场是否已经把自己判为赢家
  bool _wonArena = false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    // 已经有一根手指在跟：额外手指不参与（双指缩放由外层 Listener 处理）
    if (_pointer != null) {
      startTrackingPointer(event.pointer, event.transform);
      resolvePointer(event.pointer, GestureDisposition.rejected);
      return;
    }
    _pointer = event.pointer;
    _downPosition = event.position;
    _upPosition = null;
    _wonArena = false;
    pendingTapIntent = captureTapIntent?.call();
    startTrackingPointer(event.pointer, event.transform);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _pointer) return;

    if (event is PointerMoveEvent) {
      // 点击时手指会有 1~2px 抖动，超过阈值就让位给拖动识别器
      if ((event.position - _downPosition).distance > kTapSlopDp) _reject();
      return;
    }

    if (event is PointerUpEvent) {
      final distance = (event.position - _downPosition).distance;
      if (distance > kTapSlopDp) {
        _reject();
        return;
      }
      // 不在这里 resolve: 让竞技场结算来裁决（见类说明）。
      // 只有一个成员时竞技场在按下那一刻就裁决完了, 所以还要在这里补一次。
      _upPosition = event.position;
      _checkUp();
      return;
    }

    if (event is PointerCancelEvent) _reject();
  }

  /// 竞技场已经判自己赢、并且抬起位置也有值 → 才真正发单击
  void _checkUp() {
    final position = _upPosition;
    if (!_wonArena || position == null) return;
    _upPosition = null;
    _handleTapUp(position);
    _finish();
  }

  void _handleTapUp(Offset position) {
    final lastPosition = _lastTapPosition;
    final bool isSecondTap =
        lastPosition != null &&
        (_doubleTapTimer?.isActive ?? false) &&
        (position - lastPosition).distance <= kDoubleTapSlopDp;

    if (isSecondTap) {
      // 第二下：撤销「待确认的单击」，只发双击
      _cancelPendingTap();
      _stopDoubleTapWindow();
      pendingTapIntent = captureTapIntent?.call();
      try {
        onDoubleTap?.call(position);
      } finally {
        pendingTapIntent = null;
      }
      return;
    }

    if (deferSingleTap) {
      _pendingPosition = position;
      _pendingIntent = pendingTapIntent;
      _pendingTimer?.cancel();
      _pendingTimer = Timer(doubleTapWindow, () {
        _pendingTimer = null;
        final pending = _pendingPosition;
        _pendingPosition = null;
        pendingTapIntent = _pendingIntent;
        _pendingIntent = null;
        if (pending != null) {
          try {
            onTap?.call();
          } finally {
            pendingTapIntent = null;
          }
        }
      });
    } else {
      pendingTapIntent = captureTapIntent?.call();
      try {
        onTap?.call();
      } finally {
        pendingTapIntent = null;
      }
    }

    // 开一个新的双击窗口，等可能的第二下
    _lastTapPosition = position;
    _doubleTapTimer?.cancel();
    _doubleTapTimer = Timer(doubleTapWindow, () {
      _doubleTapTimer = null;
      _lastTapPosition = null;
    });
  }

  void _stopDoubleTapWindow() {
    _doubleTapTimer?.cancel();
    _doubleTapTimer = null;
    _lastTapPosition = null;
  }

  void _cancelPendingTap() {
    _pendingTimer?.cancel();
    _pendingTimer = null;
    _pendingPosition = null;
    pendingTapIntent = null;
  }

  void _reject() {
    resolve(GestureDisposition.rejected);
    _finish();
  }

  void _finish() {
    _upPosition = null;
    _wonArena = false;
    final pointer = _pointer;
    _pointer = null;
    if (pointer != null) stopTrackingPointer(pointer);
  }

  @override
  void acceptGesture(int pointer) {
    if (pointer != _pointer) return;
    // 竞技场判自己赢: 单成员时这会发生在按下那一刻, 真正的单击等抬起再发
    _wonArena = true;
    _checkUp();
  }

  @override
  void rejectGesture(int pointer) {
    // 拖动 / 长按 / 更深层的按钮赢了：不触发单击，同时清掉双击配对，
    // 免得「长按松手之后紧随的一下点击」被误判成双击
    _cancelPendingTap();
    _stopDoubleTapWindow();
    _finish();
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _pointer = null;
    _upPosition = null;
    _wonArena = false;
  }

  @override
  void dispose() {
    _cancelPendingTap();
    _stopDoubleTapWindow();
    super.dispose();
  }

  @override
  String get debugDescription => 'player tap';
}

/// 单击允许的最大位移（dp）：超过就当成拖动
const double kTapSlopDp = 18.0;

/// 双击窗口（两次抬起的间隔）
const Duration kDoubleTapWindow = Duration(milliseconds: 300);

/// 双击允许的两次落点距离（dp）
const double kDoubleTapSlopDp = 60.0;
