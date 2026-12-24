import 'package:iris/hooks/player/playback_tls.dart';

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_zustand/flutter_zustand.dart';
import 'package:iris/hooks/player/playback_load_session.dart';
import 'package:iris/models/file.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_play_queue_store.dart';
import 'package:iris/store/use_storage_store.dart';
import 'package:iris/utils/logger.dart';
import 'package:iris/utils/playback_error_reason.dart';
import 'package:iris/utils/focus_pause.dart';
import 'package:iris/utils/platform.dart';
import 'package:iris/utils/replay_gain.dart';
import 'package:iris/utils/wait_for_first_frame.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class PlayerEngine {
  PlayerEngine({
    required this.player,
    required this.controller,
    required this.playQueue,
    required this.currentPlayIndex,
    required this.entryIndex,
    required this.isReady,
    required this.loadedGeneration,
    required this.ownsCurrentMedia,
    required this.file,
    required this.isInitializing,
    required this.loadError,
    required this.runtimeError,
    required this.init,
    required this.clearRuntimeError,
  });

  final Player player;
  final VideoController controller;
  final List<PlayQueueItem> playQueue;
  final int currentPlayIndex;
  final int entryIndex;
  final bool isReady;

  /// 最近一次**成功装载**的代次 (见 [PlaybackLoadedGeneration]): 同一份媒体
  /// 重新 open 会拿到新代次, 运行期错误则保持原值。
  final int loadedGeneration;

  final bool Function() ownsCurrentMedia;
  final FileItem? file;
  final bool isInitializing;

  /// 装载期致命错误 (open / 首帧 / 前置准备失败)。
  final Object? loadError;

  /// 运行期可恢复错误 (后端 error 流)。
  final String? runtimeError;

  /// 任一错误 (null = 正常)。UI 的「有错误」判断都看它。
  Object? get error => loadError ?? runtimeError;

  /// 错误原因的原始对象, 供错误卡片映射为一行短原因。
  Object? get errorDetail => loadError ?? runtimeError;

  /// true = 运行期错误 (播放中断), false = 装载期错误 (播放失败)。
  bool get errorIsRuntime => loadError == null && runtimeError != null;

  final Future<void> Function(FileItem file) init;
  final VoidCallback clearRuntimeError;
}

/// 「成功装载」代次的去重记录。
///
/// 装载成功一次就前进一代; 换片 / 重新 open 都会拿到新的代次。
/// 运行期错误 (后端 error 流) **不**前进: 清错重试续的是同一份媒体与位置,
/// 进度恢复不能因为 `isReady` 短暂变 false 而重放一次 seek (见
/// `use_player_progress.dart`)。
class PlaybackLoadedGeneration {
  int _value = 0;
  Object? _key;

  /// 当前代次; 0 表示还没有成功装载过。
  int get value => _value;

  /// 每次 build 调用: [ready] 为 true 且 [key] 与上次成功装载不同就前进一次。
  int update({required bool ready, required Object? key}) {
    if (!ready || key == null) return _value;
    if (key == _key) return _value;
    _key = key;
    return ++_value;
  }
}

/// 进程级的「后台自动暂停」状态 (Android 非画中画后台)。
///
/// 由 `use_app_lifecycle` 的生命周期回调写入: 后台期间保持
/// [isHeldInBackground], 于是装载完成 / 自动补播的 open 不会在后台出声;
/// 只有由后台策略暂停的内容才记 [pausedByBackground], 回前台只续播它。
/// 只描述生命周期, 不参与持久化。
class BackgroundPlaybackState {
  BackgroundPlaybackState._();

  static bool _heldInBackground = false;
  static bool _pausedByBackground = false;

  /// 当前是否处于"后台按住自动播放"的时间窗。
  static bool get isHeldInBackground => _heldInBackground;

  /// 是否欠用户一次回前台续播 (只记录由后台策略造成的暂停)。
  static bool get pausedByBackground => _pausedByBackground;

  static void setHeldInBackground(bool held) {
    _heldInBackground = held;
  }

  static void setPausedByBackground(bool paused) {
    _pausedByBackground = paused;
  }

  /// 卸载播放页 / 测试夹具重置。
  static void reset() {
    _heldInBackground = false;
    _pausedByBackground = false;
  }
}

/// 本地 / 网络源用不同的 open 超时: 15 秒对休眠的网络盘或慢速 WebDAV 可能
/// 不够, 会误报失败; 本地文件用更长的超时没有意义 (坏档很快会失败)。
const Duration localOpenTimeout = Duration(seconds: 15);
const Duration networkOpenTimeout = Duration(seconds: 30);

/// 网络源首次装载失败后自动重试的次数与间隔。本地文件与配置类错误不重试。
const int networkLoadRetryCount = 1;
const Duration networkLoadRetryDelay = Duration(seconds: 2);

PlayerEngine usePlayerEngine(BuildContext context) {
  final player = useMemoized(
    () => Player(configuration: const PlayerConfiguration(libass: false)),
  );
  final controller = useMemoized(() => createPlaybackController(player));
  final session = useMemoized(PlaybackLoadSession.new);
  useListenable(session);

  useEffect(() {
    return () {
      session.dispose();
      unawaited(player.stop().catchError((_) {}));
      unawaited(player.dispose().catchError((_) {}));
    };
  }, const []);

  final playQueue = usePlayQueueStore().select(
    context,
    (state) => state.playQueue,
  );
  final currentIndex = usePlayQueueStore().select(
    context,
    (state) => state.currentIndex,
  );
  final currentPlayIndex = useMemoized(
    () => playQueue.indexWhere((element) => element.index == currentIndex),
    [playQueue, currentIndex],
  );
  final file = currentPlayIndex < 0 ? null : playQueue[currentPlayIndex].file;

  Future<void> init(FileItem file) async {
    if (file.uri.isEmpty) return;
    final bool networkSource = isNetworkPlaybackSource(file.uri);
    var attempt = 0;
    while (true) {
      final loading = session.load(
        identity: (file, currentIndex),
        errors: player.stream.error,
        ready: () async {
          try {
            await controller.platform.future.timeout(
              const Duration(seconds: 2),
            );
          } catch (e) {
            logger('Video output not ready: $e');
            // 不让视频带着失效的输出继续打开，音频文件仍可独立播放。
            if (file.type == ContentType.video) rethrow;
          }
          await ensurePlaybackTls(player, file.uri);
          // 准备期间可能已换片。让 session 在准备完成后检查代际，再发起 open。
          await applyReplayGain(
            player,
            enabled: useAppStore().state.replayGain,
          );
        },
        open: () async {
          final storage = useStorageStore().findById(file.storageId);
          final auth = storage?.getAuthForUri(file.uri);
          // Always paused: a cancelled native open must never start old audio.
          await player
              .open(
                Media(
                  file.uri,
                  httpHeaders: auth != null ? {'authorization': auth} : {},
                ),
                play: false,
              )
              .timeout(networkSource ? networkOpenTimeout : localOpenTimeout);
        },
        firstFrame: () async {
          if (file.type == ContentType.video) {
            await waitForFirstFrame(controller);
          }
        },
        shouldPlay: () {
          final appStore = useAppStore().state;
          final bool shouldAutoPlay =
              appStore.autoPlay &&
              !shouldSkipAutoPlayForFocusLoss(
                isDesktop: isDesktop,
                pauseOnFocusLoss: appStore.pauseOnFocusLoss,
              );
          // 后台期间才完成的 open 不能出声: 外壳的 Video 只能在"已经在播放"
          // 时暂停 (见 video_texture.dart), 靠它兜不住这条路径。
          if (BackgroundPlaybackState.isHeldInBackground) {
            // 只有"本来会播"(autoPlay 允许) 的装载才欠一次回前台续播:
            // autoPlay=false 时用户并不期望它开始播放, 不能借后台把这条
            // 播放意图记下来, 否则回前台会抢在用户意之外出声。
            if (shouldAutoPlay) {
              BackgroundPlaybackState.setPausedByBackground(true);
            }
            return false;
          }
          return shouldAutoPlay;
        },
        play: player.play,
      );

      // load 在首次 await 前同步创建代际。旧请求不能借新条目的错误重试旧文件。
      final int generation = session.generation;
      await loading;
      if (!session.isAlive || session.generation != generation) return;
      final Object? loadError = session.loadError;
      if (loadError == null) return;
      if (!networkSource || attempt >= networkLoadRetryCount) return;
      // 配置类错误 (WebDAV origin 变了 / 证书) 重试不会好, 直接显示原因。
      final reason = classifyPlaybackError(loadError);
      if (reason == PlaybackErrorReason.connectionChanged ||
          reason == PlaybackErrorReason.certificate) {
        return;
      }
      attempt++;
      logger('Retrying network media load ($attempt): ${file.uri}');
      await Future<void>.delayed(networkLoadRetryDelay * attempt);
      // 等待期间换片 / 卸载会 invalidate 这次装载, 不能再用旧目标重试。
      if (!session.isAlive || session.generation != generation) return;
    }
  }

  usePlaybackEntryEffect(
    file: file,
    entryIndex: currentIndex,
    load: () => unawaited(init(file!)),
    stop: () => unawaited(player.stop().catchError((_) {})),
    invalidate: session.invalidate,
  );

  final bool isReady =
      file != null &&
      !session.initializing &&
      !session.hasError &&
      session.loadedIdentity == (file, currentIndex);

  // 成功装载代次: 装载成功且代际没有被换片作废时才前进。运行期错误不改
  // 代次 —— 清错重试还是同一次装载, 进度恢复不能重放。
  final loadedGeneration = useMemoized(PlaybackLoadedGeneration.new)
      .update(ready: isReady, key: (file, currentIndex, session.generation));

  return PlayerEngine(
    player: player,
    controller: controller,
    playQueue: playQueue,
    currentPlayIndex: currentPlayIndex,
    entryIndex: currentIndex,
    isReady: isReady,
    loadedGeneration: loadedGeneration,
    ownsCurrentMedia: () =>
        file != null && session.loadedIdentity == (file, currentIndex),
    file: file,
    isInitializing: session.initializing,
    loadError: session.loadError,
    runtimeError: session.runtimeError,
    init: init,
    clearRuntimeError: session.clearRuntimeError,
  );
}
