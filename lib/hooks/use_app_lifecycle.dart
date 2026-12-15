import 'dart:async';
import 'dart:ui';

import 'package:flutter/widgets.dart' show ModalRoute;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_zustand/flutter_zustand.dart';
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

void useAppLifecycle() {
  final context = useContext();

  AppLifecycleState? appLifecycleState = useAppLifecycleState();

  // 画中画 / 后台暂停的判定需要的播放状态快照。用 select 而不是
  // context.read: 这些值在 build 时就拿, 生命周期事件到达时直接用。
  final bool isPlaying = context.select<MediaPlayer, bool>(
    (player) => player.isPlaying,
  );
  final bool hasPlaybackError =
      context.select<MediaPlayer, String?>((player) => player.error) != null;
  final bool pictureInPictureEnabled = useAppStore().select(
    context,
    (state) => state.pictureInPicture,
  );
  final bool isPictureInPicture = usePlayerUiStore().select(
    context,
    (state) => state.isPictureInPicture,
  );
  final bool isShortVideoMode = usePlayerUiStore().select(
    context,
    (state) => state.isShortVideoMode,
  );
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

  // 从"被我们自动暂停"回到前台时续播; 用户自己暂停不算。
  final pausedByLifecycle = useRef(false);

  useEffect(() {
    if (appLifecycleState == null) return null;

    // paused: 移动端切后台 / 锁屏
    // hidden / detached: 桌面最小化、引擎退出 —— 桌面没有 paused,
    // 只认 paused 会让"最小化后直接关机"丢掉这段进度。
    const saveStates = {
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.detached,
    };
    if (!saveStates.contains(appLifecycleState)) return null;

    logger('App lifecycle state: $appLifecycleState');
    try {
      unawaited(
        context.read<MediaPlayer>().saveProgress().catchError((Object e) {
          logger('Save progress on background failed: $e');
        }),
      );
    } catch (e) {
      logger('App lifecycle state error: $e');
    }
    return null;
  }, [appLifecycleState]);

  // 审计报告 🟡「Android 后台与锁屏继续出声」的最小修复（方案 A：只在应用内
  // 播放）：非画中画的后台就暂停，回前台按原状态续播。音频焦点 / 媒体通知 /
  // 前台服务属于方案 B，需要原生改动，本轮不做（见报告「待实测/暂缓」）。
  useEffect(() {
    if (!isAndroid || appLifecycleState == null) return null;

    final bool autoPictureInPictureArmed = shouldArmAutoPictureInPicture(
      enabled: pictureInPictureEnabled,
      supported: PictureInPicture.isSupported,
      isVideo: file?.type == ContentType.video,
      isPlaying: isPlaying,
      isShortVideoMode: isShortVideoMode,
      hasError: hasPlaybackError,
      // 弹层开着时原生也不会自动进小窗；此时离开应用同样应该暂停。
      hasOverlay: !(ModalRoute.of(context)?.isCurrent ?? true),
    );

    if (shouldPauseOnBackground(
      isAndroid: isAndroid,
      lifecycle: appLifecycleState,
      isInPictureInPicture: isPictureInPicture,
      autoPictureInPictureArmed: autoPictureInPictureArmed,
    )) {
      final player = context.read<MediaPlayer>();
      if (player.isPlaying) {
        pausedByLifecycle.value = true;
        unawaited(player.pause());
        logger('Paused playback after the app moved to the background');
      }
    } else if (shouldResumeAfterBackground(
      isAndroid: isAndroid,
      lifecycle: appLifecycleState,
      pausedByLifecycle: pausedByLifecycle.value,
    )) {
      pausedByLifecycle.value = false;
      unawaited(context.read<MediaPlayer>().play());
      logger('Resumed playback after the app returned to the foreground');
    }
    return null;
  }, [appLifecycleState]);

  // 后台期间才真正开始播放（例如装载/首帧在后台完成、自动连播）时同样暂停。
  // 上面的 effect 只在生命周期转换那一刻检查 isPlaying；转换之后才开始的
  // 播放不会再有生命周期事件，必须在这里补上。
  useEffect(() {
    if (!isAndroid || appLifecycleState == null || !isPlaying) return null;
    if (shouldPauseOnBackground(
      isAndroid: isAndroid,
      lifecycle: appLifecycleState,
      isInPictureInPicture: isPictureInPicture,
      autoPictureInPictureArmed: false,
    )) {
      pausedByLifecycle.value = true;
      unawaited(context.read<MediaPlayer>().pause());
      logger(
        'Paused playback that started after the app moved to the background',
      );
    }
    return null;
  }, [isPlaying, appLifecycleState]);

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
