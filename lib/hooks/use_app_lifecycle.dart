import 'dart:async';

import 'package:flutter/widgets.dart'
    show AppLifecycleState, ModalRoute, WidgetsBinding;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_zustand/flutter_zustand.dart';
import 'package:iris/hooks/player/use_player_engine.dart'
    show BackgroundPlaybackState;
import 'package:iris/models/file.dart';
import 'package:iris/models/player.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_play_queue_store.dart';
import 'package:iris/store/use_player_ui_store.dart';
import 'package:iris/utils/background_playback.dart';
import 'package:iris/utils/logger.dart';
import 'package:iris/utils/picture_in_picture.dart';
import 'package:iris/utils/platform.dart';
import 'package:provider/provider.dart';

/// 进入后台需要落盘进度的那几个状态。
///
/// paused: 移动端切后台 / 锁屏
/// hidden / detached: 桌面最小化、引擎退出 —— 桌面没有 paused,
/// 只认 paused 会让"最小化后直接关机"丢掉这段进度。
const Set<AppLifecycleState> _saveStates = {
  AppLifecycleState.paused,
  AppLifecycleState.hidden,
  AppLifecycleState.detached,
};

void useAppLifecycle({bool? debugIsAndroidOverride}) {
  final context = useContext();
  final bool android = debugIsAndroidOverride ?? isAndroid;

  // 事件回调里现读的状态: hidden / paused 会停帧, build 时捕获的播放快照
  // 在后台是"冻结"的, 不能作为判定依据。
  final appStore = useAppStore();
  final playerUi = usePlayerUiStore();
  final playQueueStore = usePlayQueueStore();

  // 弹层 / 弹窗压住播放页时, 原生也不会自动进小窗; 这种状态下离开应用同样
  // 应该暂停。路由状态只能在 build 里查 (HookElement 不允许在生命周期回调里
  // 查 InheritedWidget), 后台里也不会再有新的 build, 所以 build 时存一份。
  final hasOverlay = useRef(false);
  hasOverlay.value = !(ModalRoute.of(context)?.isCurrent ?? true);

  FileItem? currentFile() {
    final queue = playQueueStore.state;
    final index = queue.playQueue.indexWhere(
      (item) => item.index == queue.currentIndex,
    );
    return queue.playQueue.isEmpty || index < 0
        ? null
        : queue.playQueue[index].file;
  }

  /// 生命周期事件到达时**直接**执行, 不依赖 rebuild。
  ///
  /// 原来的实现把"进后台 -> 暂停 -> 保存进度"写在 `useAppLifecycleState()`
  /// 触发的 effect 里; 但 hidden / paused 期间 Flutter 会停帧, 重建根本不会
  /// 发生 —— 无帧 (暂停帧 / 隐藏窗口) 进后台时不记暂停意图、不保存进度,
  /// 回前台也不续播。所以必须挂在 WidgetsBindingObserver 的回调里
  /// (`useOnAppLifecycleStateChange` 就是它), 在回调里同步执行。
  void sync(AppLifecycleState? lifecycle) {
    if (lifecycle == null || !context.mounted) return;

    final MediaPlayer player;
    try {
      player = context.read<MediaPlayer>();
    } catch (e) {
      logger('App lifecycle state error: $e');
      return;
    }

    if (_saveStates.contains(lifecycle)) {
      logger('App lifecycle state: $lifecycle');
      unawaited(
        player.saveProgress().catchError((Object e) {
          logger('Save progress on background failed: $e');
        }),
      );
    }

    final ui = playerUi.state;
    // 短视频模式有自己的播放器池与后台策略 (useShortVideoPoolLifecycle):
    // 这里只负责落盘, 不重复暂停 / 续播。
    if (ui.isShortVideoMode) return;

    // 审计报告 🟡「Android 后台与锁屏继续出声」的最小修复（方案 A：只在应用内
    // 播放）：非画中画的后台就暂停，回前台只续播「因后台暂停」的内容。
    // 音频焦点 / 媒体通知 / 前台服务属于方案 B，需要原生改动，本轮不做
    // （见报告「待实测/暂缓」）。
    final bool inBackground = shouldPauseOnBackground(
      isAndroid: android,
      lifecycle: lifecycle,
      isInPictureInPicture: ui.isPictureInPicture,
      autoPictureInPictureArmed: shouldArmAutoPictureInPicture(
        enabled: appStore.state.pictureInPicture,
        supported: PictureInPicture.isSupported,
        isVideo: currentFile()?.type == ContentType.video,
        isPlaying: player.isPlaying,
        isShortVideoMode: ui.isShortVideoMode,
        hasError: player.error != null,
        hasOverlay: hasOverlay.value,
      ),
    );

    // 后台期间才完成的 open 看到这个标记就不出声（见 use_player_engine 的
    // shouldPlay），否则"打开后立刻切后台"会在这里漏掉一段后台播放。
    BackgroundPlaybackState.setHeldInBackground(inBackground);

    if (inBackground) {
      if (!player.isPlaying) return;
      // 只有真的被我们暂停的内容才欠一次续播; 用户自己暂停的不算。
      BackgroundPlaybackState.setPausedByBackground(true);
      unawaited(
        player.pause().catchError((Object e) {
          logger('Pause playback on background failed: $e');
        }),
      );
      logger('Paused playback after the app moved to the background');
      return;
    }

    if (shouldResumeAfterBackground(
      isAndroid: android,
      lifecycle: lifecycle,
      pausedByLifecycle: BackgroundPlaybackState.pausedByBackground,
    )) {
      BackgroundPlaybackState.setPausedByBackground(false);
      unawaited(
        player.play().catchError((Object e) {
          logger('Resume playback after the app returned failed: $e');
        }),
      );
      logger('Resumed playback after the app returned to the foreground');
    }
  }

  // 观察者回调不依赖 build: 停帧的后台里 build 里的 effect 不会跑。
  useOnAppLifecycleStateChange((_, state) => sync(state));

  useEffect(() {
    sync(WidgetsBinding.instance.lifecycleState);
    // 后台里原生侧迟到的画中画状态回调同样没有帧 (Android 自动进入小窗),
    // 直接订阅 store, 不等下一次 build。
    final subscription = playerUi.stream
        .map((state) => state.isPictureInPicture)
        .distinct()
        .listen((_) => sync(WidgetsBinding.instance.lifecycleState));
    return () {
      unawaited(subscription.cancel());
      // 离开播放页后不能把"欠一次续播"留给下一次挂载。
      BackgroundPlaybackState.reset();
    };
  }, const []);

  final playQueue = usePlayQueueStore().select(
    context,
    (state) => state.playQueue,
  );
  final int currentIndex = usePlayQueueStore().select(
    context,
    (state) => state.currentIndex,
  );
  final FileItem? file = useMemoized(() {
    final index = playQueue.indexWhere(
      (element) => element.index == currentIndex,
    );
    return playQueue.isEmpty || index < 0 ? null : playQueue[index].file;
  }, [playQueue, currentIndex]);

  // 长时间播放中途崩溃 / 被系统杀掉时的兜底: 播放中每 30s 检查一次,
  // 只有位置前进超过 20s 才真正写盘 (历史是整份 JSON 加密写, 别写太勤)。
  final lastAutoSavePosition = useRef<Duration?>(null);
  useEffect(() {
    lastAutoSavePosition.value = null;
    final timer = Timer.periodic(const Duration(seconds: 30), (tick) async {
      if (!context.mounted) return;
      try {
        final player = context.read<MediaPlayer>();
        if (!player.isPlaying || player.duration == Duration.zero) return;

        final last = lastAutoSavePosition.value;
        if (last != null &&
            (player.position - last).inMilliseconds.abs() < 20000) {
          return;
        }
        await player.saveProgress();
        if (tick.isActive) lastAutoSavePosition.value = player.position;
      } catch (e) {
        logger('Auto save progress failed: $e');
      }
    });
    return timer.cancel;
  }, [file, currentIndex]);
}
