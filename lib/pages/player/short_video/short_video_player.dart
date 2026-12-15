import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_zustand/flutter_zustand.dart';
import 'package:iris/models/player.dart';
import 'package:iris/pages/player/short_video/short_video_pool.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_play_queue_store.dart';
import 'package:iris/store/use_player_ui_store.dart';
import 'package:iris/store/use_storage_store.dart';
import 'package:iris/utils/background_playback.dart';
import 'package:iris/utils/logger.dart';
import 'package:iris/utils/platform.dart';
import 'package:iris/utils/short_video.dart';
import 'package:media_kit/media_kit.dart';

/// 短视频模式的播放器适配层。
///
/// 池本身 (`short_video_pool.dart`) 只负责槽位调度 / 预载 / 进度,
/// 这里负责把"当前槽位"包装成界面使用的 [MediaPlayer]：
/// 播放控制、seek、截图, 以及把池的当前槽位状态映射成 UI 快照。

/// 时长取值: 优先非零值 (流事件可能缺失, 此时以同步状态兜底)
Duration _preferNonZero(Duration? preferred, Duration fallback) {
  if (preferred != null && preferred > Duration.zero) return preferred;
  if (fallback > Duration.zero) return fallback;
  return preferred ?? fallback;
}

/// 短视频模式专用的 MediaPlayer, 附带播放器池供预载页面显示画面
class ShortVideoMediaKitPlayer extends MediaKitPlayer {
  final ShortVideoPool pool;

  ShortVideoMediaKitPlayer({
    required this.pool,
    required super.player,
    required super.controller,
    required super.audio,
    required super.audios,
    required super.isInitializing,
    required super.isPlaying,
    required super.position,
    required super.duration,
    required super.buffer,
    required super.width,
    required super.height,
    super.error,
    super.errorDetail,
    super.errorIsRuntime,
    required super.saveProgress,
    required super.play,
    required super.pause,
    required super.backward,
    required super.forward,
    required super.stepBackward,
    required super.stepForward,
    required super.seek,
    super.screenshot,
    super.getStats,
  });
}

/// Keep the current player's playback intent while dropping background neighbours.
/// Inactive can be a focus change or a transient PiP transition: wait for an
/// actual hidden/paused state, and restore only on resumed (or confirmed PiP).
void useShortVideoPoolLifecycle(
  ShortVideoPool pool, {
  PlayerUiStore? playerUiStore,
}) {
  final ui = playerUiStore ?? usePlayerUiStore();
  void sync(AppLifecycleState? lifecycle) {
    // Android 非画中画后台：装载完成或自动补播也不能出声；回到前台后由
    // 下一帧的播放路径（或用户操作）重新决定，不在这里强制续播。
    final pausedInBackground =
        isAndroid &&
        !ui.state.isPictureInPicture &&
        shouldPauseOnBackground(
          isAndroid: isAndroid,
          lifecycle: lifecycle,
          isInPictureInPicture: ui.state.isPictureInPicture,
          autoPictureInPictureArmed: false,
        );
    pool.setPausedInBackground(pausedInBackground);
    if (!pausedInBackground) pool.resumeIfPausedInBackground();
    if (ui.state.isPictureInPicture ||
        lifecycle == null ||
        lifecycle == AppLifecycleState.resumed) {
      pool.setPreloadingEnabled(true);
    } else if (lifecycle == AppLifecycleState.hidden ||
        lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.detached) {
      pool.setPreloadingEnabled(false);
    }
  }

  // useAppLifecycleState only rebuilds its host. Hidden/paused disables frames,
  // so resource work must run from the observer callback, not a build effect.
  useOnAppLifecycleStateChange((_, state) => sync(state));
  useEffect(() {
    sync(WidgetsBinding.instance.lifecycleState);
    // A late native PiP callback can also arrive with frames disabled. Observe
    // the store directly rather than waiting for a context.select rebuild.
    final subscription = ui.stream
        .map((state) => state.isPictureInPicture)
        .distinct()
        .listen((_) => sync(WidgetsBinding.instance.lifecycleState));
    return () => unawaited(subscription.cancel());
  }, [pool, ui]);
}

/// 短视频模式的 Media Kit 播放器池宿主
MediaPlayer useShortVideoMediaKitPlayer(BuildContext context) {
  final playQueue = usePlayQueueStore().select(
    context,
    (state) => state.playQueue,
  );
  final currentIndex = usePlayQueueStore().select(
    context,
    (state) => state.currentIndex,
  );

  final items = useMemoized(() => getVideoItems(playQueue), [playQueue]);
  final currentFeedIndex = useMemoized(
    () => items.indexWhere((item) => item.index == currentIndex),
    [items, currentIndex],
  );

  final pool = useMemoized(
    () => ShortVideoPool(
      buildMedia: (file) {
        final storage = useStorageStore().findById(file.storageId);
        final auth = storage?.getAuthForUri(file.uri);
        return Media(
          file.uri,
          httpHeaders: auth != null ? {'authorization': auth} : {},
        );
      },
    ),
  );

  useEffect(() {
    return () => pool.dispose();
  }, [pool]);

  // 槽位装载完成 / 失败时刷新界面
  useListenable(pool);

  pool.reconcile(currentFeedIndex, items);
  useShortVideoPoolLifecycle(pool);

  final rate = useAppStore().select(context, (state) => state.rate);
  final volume = useAppStore().select(context, (state) => state.volume);
  final isMuted = useAppStore().select(context, (state) => state.isMuted);

  useShortVideoPlaybackSettings(
    pool.slots,
    rate: rate,
    volume: isMuted ? 0 : volume.toDouble(),
  );

  final active =
      pool.slotFor(currentFeedIndex) ?? pool.activeSlot ?? pool.slots.first;
  final activePlayer = active.player;

  // 注意: media_kit 的流不重放历史事件, 订阅开始前发生的事件会错过
  // (预载槽位在激活前就已经打开完毕), 因此用同步的 state 做兜底。
  final playing =
      useStream(activePlayer.stream.playing, preserveState: false).data ??
      activePlayer.state.playing;
  final position =
      useStream(activePlayer.stream.position, preserveState: false).data ??
      activePlayer.state.position;
  final duration = _preferNonZero(
    useStream(activePlayer.stream.duration, preserveState: false).data,
    activePlayer.state.duration,
  );
  final videoParams =
      useStream(activePlayer.stream.videoParams, preserveState: false).data ??
      activePlayer.state.videoParams;

  Future<void> play() async {
    final slot = pool.slotFor(pool.currentFeedIndex);
    if (slot == null) return;
    // 运行期中断 (播放中的后端报错) 点重试 = 续播: 媒体和进度都还在,
    // 重新 open 只会再走一遍纹理重建, 反而放大 media_kit 的纹理竞态。
    if (slot.error != null && slot.errorIsRuntime) {
      pool.userPaused = false;
      pool.clearError(slot);
      pool.playSlot(slot);
      return;
    }
    // 装载失败后点播放 = 重试: 重新 open 一次, 而不是对着空播放器 play()
    if (slot.error != null) {
      pool.reopen(slot);
      return;
    }
    pool.userPaused = false;
    // Loading (including a background stop ahead of this open) owns playback:
    // record intent now and let its current generation play after the load.
    if (slot.initializing) return;
    // 播放器可能正在销毁 (模式刚退出), 失败时忽略
    pool.playSlot(slot);
  }

  Future<void> pause() async {
    final slot = pool.slotFor(pool.currentFeedIndex);
    if (slot == null) return;
    pool.userPaused = true;
    try {
      await slot.player.pause();
    } catch (e) {
      logger('Short video pause error: $e');
    }
  }

  Future<void> seek(Duration newPosition) async {
    final slot = pool.slotFor(pool.currentFeedIndex);
    if (slot == null) return;
    final liveDuration = _preferNonZero(duration, slot.player.state.duration);
    try {
      newPosition.inMilliseconds < 0
          ? await slot.player.seek(Duration.zero)
          : liveDuration > Duration.zero && newPosition > liveDuration
          ? await slot.player.seek(liveDuration)
          : await slot.player.seek(newPosition);
    } catch (e) {
      logger('Short video seek error: $e');
    }
  }

  Future<void> backward(int seconds) async =>
      await seek(Duration(seconds: position.inSeconds - seconds));

  Future<void> forward(int seconds) async =>
      await seek(Duration(seconds: position.inSeconds + seconds));

  Future<void> stepBackward() async {
    final nativePlayer = pool.slotFor(pool.currentFeedIndex)?.player.platform;
    if (nativePlayer is NativePlayer) {
      try {
        await nativePlayer.command(['frame-back-step']);
      } catch (e) {
        logger('Short video step backward error: $e');
      }
    }
  }

  Future<void> stepForward() async {
    final nativePlayer = pool.slotFor(pool.currentFeedIndex)?.player.platform;
    if (nativePlayer is NativePlayer) {
      try {
        await nativePlayer.command(['frame-step']);
      } catch (e) {
        logger('Short video step forward error: $e');
      }
    }
  }

  Future<void> saveProgress() async {
    final slot = pool.slotFor(pool.currentFeedIndex);
    if (slot != null && slot.played) await pool.saveSlotProgress(slot);
    await pool.flushPendingSaves();
  }

  return ShortVideoMediaKitPlayer(
    pool: pool,
    player: activePlayer,
    controller: active.controller,
    audio: AudioTrack.no(),
    audios: const [],
    isInitializing: active.initializing,
    isPlaying: playing,
    position: duration == Duration.zero ? Duration.zero : position,
    duration: duration,
    buffer: Duration.zero,
    width: videoParams.w?.toDouble() ?? 0,
    height: videoParams.h?.toDouble() ?? 0,
    error: active.error,
    // 与主播放界面同口径: 带上原始错误对象与「运行期 / 装载期」标记,
    // 错误卡片才能显示「播放中断 / 无法播放」和一行可读原因。
    errorDetail: active.errorDetail,
    errorIsRuntime: active.errorIsRuntime,
    play: play,
    pause: pause,
    backward: backward,
    forward: forward,
    stepBackward: stepBackward,
    stepForward: stepForward,
    seek: seek,
    saveProgress: saveProgress,
    screenshot: () async {
      try {
        return await activePlayer.screenshot(format: 'image/jpeg');
      } catch (e) {
        logger('Error taking screenshot: $e');
        return null;
      }
    },
    getStats: () => const {},
  );
}

/// The pool applies initial settings after video output is ready. An assigned
/// file alone does not mean the native player can accept commands yet.
void useShortVideoPlaybackSettings(
  List<ShortVideoSlot> slots, {
  required double rate,
  required double volume,
}) {
  // Once output exists, changes must also reach players still in open().
  final ready = slots.where(
    (slot) => slot.loadedFile != null && slot.controller.notifier.value != null,
  );
  useEffect(() {
    for (final slot in ready) {
      unawaited(
        slot.player.setRate(rate).catchError((Object error) {
          logger('Short video rate update failed: $error');
        }),
      );
    }
    return null;
  }, [rate]);
  useEffect(() {
    for (final slot in ready) {
      unawaited(
        slot.player.setVolume(volume).catchError((Object error) {
          logger('Short video volume update failed: $error');
        }),
      );
    }
    return null;
  }, [volume]);
}
