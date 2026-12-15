import 'dart:async';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_zustand/flutter_zustand.dart';
import 'package:iris/models/player.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_player_ui_store.dart';
import 'package:iris/utils/focus_pause.dart';
import 'package:iris/utils/logger.dart';
import 'package:iris/utils/platform.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

/// 桌面端「窗口失焦暂停」（类似 PotPlayer）。
///
/// 失焦时暂停正在播放的内容；重新聚焦时只恢复这次自动暂停的播放。
/// 用户自己暂停的内容、画中画里的小窗、以及已被其它入口重新开始的播放
/// 都会保持原状。实现挂 window_manager 的失焦 / 聚焦事件，并把「自动暂停」
/// 写进 [WindowFocusState]，让播放器装载后的自动补播不会在失焦期间复活。
void useFocusPause({Object? mediaKey}) {
  final context = useContext();

  final bool enabled = useAppStore().select(
    context,
    (state) => state.pauseOnFocusLoss,
  );
  final bool isPictureInPicture = usePlayerUiStore().select(
    context,
    (state) => state.isPictureInPicture,
  );
  final bool isPlaying = context.select<MediaPlayer, bool>(
    (player) => player.isPlaying,
  );

  /// 当前这次暂停是不是由失焦策略造成的。
  final autoPaused = useRef(false);

  /// 是否已经观察到播放器真的停下来了。
  ///
  /// 从失焦到 libmpv 真正暂停有一段异步延迟；这段时间里的 isPlaying 仍然
  /// 是 true，不能把它当成"用户已经切回播放"，否则快速的 Alt+Tab 会丢掉
  /// 本该执行的聚焦续播。只有先看到暂停、又看到播放重新变成 true，才说明
  /// 是别的入口在失焦期间开始了播放。
  final pauseObserved = useRef(false);

  /// 窗口当前是否聚焦。由 window_manager 的窗口事件维护，不随 build 丢失。
  final windowFocused = useRef(true);

  void pauseForFocusLoss(MediaPlayer player, String reason) {
    autoPaused.value = true;
    pauseObserved.value = false;
    WindowFocusState.setPausedByFocusLoss(true);
    unawaited(
      player.pause().catchError((Object e) {
        logger('Pause playback after window focus loss failed: $e');
      }),
    );
    logger(reason);
  }

  // 换片 / 换播放器后，上一条内容的失焦暂停状态作废。
  useEffect(() {
    autoPaused.value = false;
    pauseObserved.value = false;
    WindowFocusState.setPausedByFocusLoss(false);
    return null;
  }, [mediaKey]);

  // 打开视频时先暂停等首帧，首帧就绪后自动开始播放。如果这时窗口已经在
  // 后台，isPlaying 的变化不会伴随新的失焦事件，所以这里再按当前焦点判断
  // 一次，避免焦点暂停只在"先播放、后切走"时才生效。
  useEffect(() {
    final player = context.read<MediaPlayer>();

    if (autoPaused.value) {
      if (!isPlaying) {
        pauseObserved.value = true;
      } else if (pauseObserved.value) {
        // 失焦期间被别的入口重新开始了播放：不再欠用户一次聚焦续播。
        autoPaused.value = false;
        pauseObserved.value = false;
        WindowFocusState.setPausedByFocusLoss(false);
      }
      return null;
    }

    if (shouldPauseOnWindowBlur(
          isDesktop: isDesktop,
          enabled: enabled,
          isPlaying: isPlaying,
          isInPictureInPicture: isPictureInPicture,
        ) &&
        !windowFocused.value) {
      pauseForFocusLoss(
        player,
        'Paused playback that started while the window was unfocused',
      );
    }
    return null;
  }, [isPlaying, enabled, isPictureInPicture]);

  useEffect(() {
    if (!isDesktop) return null;

    final listener = _FocusPauseListener(
      onBlur: () {
        windowFocused.value = false;
        WindowFocusState.setFocused(false);
        final player = context.read<MediaPlayer>();
        if (!shouldPauseOnWindowBlur(
          isDesktop: isDesktop,
          enabled: enabled,
          isPlaying: player.isPlaying,
          isInPictureInPicture: isPictureInPicture,
        )) {
          return;
        }
        if (autoPaused.value) return;

        pauseForFocusLoss(
          player,
          'Paused playback after the window lost focus',
        );
      },
      onFocus: () {
        windowFocused.value = true;
        WindowFocusState.setFocused(true);
        final bool pausedByFocusLoss = autoPaused.value;
        if (!pausedByFocusLoss) return;

        autoPaused.value = false;
        pauseObserved.value = false;
        WindowFocusState.setPausedByFocusLoss(false);
        if (!shouldResumeOnWindowFocus(
          isDesktop: isDesktop,
          pausedByFocusLoss: pausedByFocusLoss,
          isInPictureInPicture: isPictureInPicture,
        )) {
          return;
        }

        unawaited(
          context.read<MediaPlayer>().play().catchError((Object e) {
            logger('Resume playback after window focus gain failed: $e');
          }),
        );
        logger('Resumed playback after the window regained focus');
      },
    );

    windowManager.addListener(listener);
    return () {
      windowManager.removeListener(listener);
      WindowFocusState.setPausedByFocusLoss(false);
    };
  }, [enabled, isPictureInPicture, mediaKey]);
}

class _FocusPauseListener extends WindowListener {
  _FocusPauseListener({required this.onBlur, required this.onFocus});

  final void Function() onBlur;
  final void Function() onFocus;

  @override
  void onWindowBlur() => onBlur();

  @override
  void onWindowFocus() => onFocus();
}
