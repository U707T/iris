import 'package:iris/hooks/player/playback_tls.dart';
import 'package:iris/hooks/player/playback_history.dart';
import 'package:iris/hooks/player/use_player_engine.dart'
    show localOpenTimeout, networkOpenTimeout;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:iris/models/file.dart';
import 'package:iris/models/progress.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/utils/logger.dart';
import 'package:iris/utils/playback_error_reason.dart';
import 'package:iris/utils/replay_gain.dart';
import 'package:iris/utils/settle_video_output.dart';
import 'package:iris/utils/wait_for_first_frame.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// 播放器池大小: 上一条 / 当前 / 下一条
const int _shortVideoPoolSize = 3;

/// media_kit_video 的视频输出通道 (Android 兜底校正画面尺寸用, 见 [_syncVideoOutputSize])
const MethodChannel _videoOutputChannel = MethodChannel(
  'com.alexmercerind/media_kit_video',
);

/// 单个播放器槽位
class ShortVideoSlot {
  ShortVideoSlot({required this.player, required this.controller});

  final Player player;
  final VideoController controller;

  /// 承载的信息流下标 (null = 空闲)
  int? feedIndex;

  /// 对应文件 (用于保存进度)
  FileItem? loadedFile;

  /// 是否正在装载
  bool initializing = false;

  /// 是否真正播放过 (未播放过的预载槽位不需要保存进度)
  bool played = false;
  int _playRequest = 0;

  /// 装载序号, 用于丢弃过期的异步结果
  int token = 0;

  /// 是否有等待执行的装载请求
  bool pendingOpen = false;

  // A slot has one native operation at a time. Reconcile replaces pendingOpen's
  // target in place; it never queues an open for every intermediate feed item.
  bool _busy = false;
  bool _stopping = false;
  bool _pendingStop = false;
  bool _hasMedia = false;

  /// 装载失败原因 (null = 正常), 由界面显示 + 重试
  String? error;

  /// 错误的原始对象: 错误卡片据此显示一行可读原因 (空则只显示标题)。
  Object? errorDetail;

  /// true = 运行期可恢复错误 (播放中断), false = 装载期致命错误。
  bool errorIsRuntime = false;

  StreamSubscription<String>? errorSubscription;
}

/// 短视频模式使用的预载播放器池:
/// 同时保持 3 个播放器实例 (上一条 / 当前 / 下一条),
/// 滑动切换时直接复用已装载的实例, 实现无缝切换。
class ShortVideoPool extends ChangeNotifier {
  ShortVideoPool({
    required this.buildMedia,
    List<ShortVideoSlot>? initialSlots,
    this.loadSlot,
    Future<void> Function(Progress)? writeProgress,
  }) : writeProgress = writeProgress ?? savePlaybackHistory {
    if (initialSlots != null) {
      slots.addAll(initialSlots);
      return;
    }
    for (var i = 0; i < _shortVideoPoolSize; i++) {
      // 字幕功能已移除: 和普通模式保持同一份 PlayerConfiguration,
      // 避免 3 个池实例各自初始化 libass。
      final player = Player(
        configuration: const PlayerConfiguration(libass: false),
      );
      slots.add(
        ShortVideoSlot(
          player: player,
          controller: createPlaybackController(player),
        ),
      );
    }
  }

  final Media Function(FileItem file) buildMedia;
  final Future<void> Function(ShortVideoSlot, FileItem)? loadSlot;
  final Future<void> Function(Progress) writeProgress;
  Future<void> _saving = Future<void>.value();
  final List<ShortVideoSlot> slots = [];

  List<PlayQueueItem> items = const [];
  int currentFeedIndex = 0;

  /// 用户是否主动暂停了当前视频 (划到新视频时重置)
  bool userPaused = false;

  ShortVideoSlot? _active;
  bool _ensureActivePending = false;
  bool _applyScheduled = false;
  bool disposed = false;
  bool _preloadingEnabled = true;
  bool _pausedInBackground = false;

  /// Whether adjacent media may be kept loaded (the current slot is unaffected).
  bool get preloadingEnabled => _preloadingEnabled;

  /// Backgrounding unloads media, retaining the three reusable players/outputs.
  /// Native stop and subsequent open share the slot's busy gate, so a late stop
  /// cannot clear a newly opened item after the app resumes.
  void setPreloadingEnabled(bool enabled) {
    if (disposed || enabled == _preloadingEnabled) return;
    _preloadingEnabled = enabled;
    reconcile(currentFeedIndex, items);
    // hidden/paused disables frames. A post-frame callback alone would defer
    // unloading until resume; a microtask also keeps native work out of build
    // when this policy changes from an initial hook effect or a PiP update.
    scheduleMicrotask(applyPending);
  }

  /// Android 非画中画后台期间：装载完成或补播时不要自动出声。
  ///
  /// 用户在后台回来后应重新按前台语义恢复自动播放；这不等同于手动暂停。
  void setPausedInBackground(bool paused) {
    if (disposed || paused == _pausedInBackground) return;
    _pausedInBackground = paused;
    if (paused) silence();
  }

  // 回到前台后重新按当前队列语义播放当前项；用户手动暂停的不抢。
  void resumeIfPausedInBackground() {
    if (disposed || _pausedInBackground || userPaused) return;
    final active = slotFor(currentFeedIndex);
    if (active != null &&
        !active.initializing &&
        !active._busy &&
        !active._pendingStop &&
        active.error == null &&
        active.player.state.playing == false) {
      playSlot(active, force: true);
    }
  }

  void _releaseSlot(ShortVideoSlot slot) {
    _collectSlotSave(slot);
    if (identical(slot, _active)) {
      _active = null;
      userPaused = false;
    }
    slot.token++;
    slot.feedIndex = null;
    slot.loadedFile = null;
    slot.pendingOpen = false;
    slot.initializing = false;
    slot.played = false;
    slot.error = null;
    slot.errorDetail = null;
    slot.errorIsRuntime = false;
    if (!slot._stopping && (slot._hasMedia || slot._busy)) {
      slot._pendingStop = true;
    }
    unawaited(slot.errorSubscription?.cancel());
    slot.errorSubscription = null;
  }

  /// 待保存的进度 (在 build 中收集, 帧后执行)
  final List<({FileItem file, Duration position, Duration duration})>
  _pendingSaves = [];

  ShortVideoSlot? slotFor(int feedIndex) {
    for (final slot in slots) {
      if (slot.feedIndex == feedIndex) return slot;
    }
    return null;
  }

  /// 最近一次处于活动状态的槽位 (当前下标暂无槽位时的兜底, 避免误用第一个槽位的画面)
  ShortVideoSlot? get activeSlot => _active;

  /// 根据当前下标决定各槽位的装载目标 (在 build 中调用)
  void reconcile(int current, List<PlayQueueItem> items) {
    if (disposed) return;

    // 队列变化时校验槽位承载的文件是否仍然匹配。
    //
    // 随机 / 恢复顺序会重排整个队列，但条目本身（PlayQueueItem.index）不变：
    // 用旧 feed 位置直接对比新列表会把当前视频也当成「换了」，导致切随机时
    // 当前视频被停止并从头重开。这里按稳定条目身份把槽位重映射到新位置，
    // 只有条目真的从队列里消失（或被替换）才释放。
    if (!identical(items, this.items)) {
      // 只有真正分配过媒体（loadedFile 非空）的槽位才按条目身份重映射；
      // 还没装载的槽位本来就靠下面按新队列重新分配，不能拿 null 去比较。
      final oldItems = this.items;
      final newFeedIndexes = <int, int>{
        for (var i = 0; i < items.length; i++) items[i].index: i,
      };
      for (final slot in slots) {
        if (slot.loadedFile == null) continue;
        final index = slot.feedIndex;
        if (index == null) continue;
        if (index >= oldItems.length) {
          _releaseSlot(slot);
          continue;
        }
        final entryIndex = oldItems[index].index;
        final int? newIndex = newFeedIndexes[entryIndex];
        if (newIndex == null || items[newIndex].file != slot.loadedFile) {
          _releaseSlot(slot);
          continue;
        }
        slot.feedIndex = newIndex;
      }
    }

    this.items = items;
    currentFeedIndex = current;

    if (items.isEmpty || current < 0 || current >= items.length) {
      silence();
      for (final slot in slots) {
        _releaseSlot(slot);
      }
      _active = null;
      _maybeSchedule();
      return;
    }

    if (!_preloadingEnabled) {
      for (final slot in slots) {
        if (slot.feedIndex != current) _releaseSlot(slot);
      }
    }
    final offsets = _preloadingEnabled ? const [0, 1, -1] : const [0];

    // 需要就绪的下标: 当前 / 下一条 / 上一条
    final needed = <int>{};
    for (final offset in offsets) {
      final index = current + offset;
      if (index >= 0 && index < items.length) needed.add(index);
    }

    // 为缺失的下标分配槽位 (当前视频优先)
    for (final offset in offsets) {
      final want = current + offset;
      if (want < 0 || want >= items.length) continue;
      if (slotFor(want) != null) continue;

      final slot = _pickReusable(needed);
      if (slot == null) continue;

      // 复用前捕获旧视频的播放进度
      _collectSlotSave(slot);

      // 立即静音被复用的槽位 (正常情况下它已经不是活动槽位, 这里是兜底:
      // 避免上一个视频的声音延续到新视频开始装载)
      if (slot.player.state.playing) {
        unawaited(slot.player.pause().catchError((_) {}));
      }

      // 邻项仍在卸载时，跳页可能只能复用当前槽。按媒体而非播放器重置暂停意图。
      if (identical(slot, _active)) _active = null;
      slot.error = null;
      slot.errorDetail = null;
      slot.errorIsRuntime = false;
      slot.feedIndex = want;
      slot.loadedFile = items[want].file;
      slot.initializing = true;
      slot.played = false;
      slot.pendingOpen = true;
      // 递增 token: 作废该槽位上一代 (旧下标) 仍在飞行中的异步操作
      slot.token++;
    }

    // 激活当前下标所在槽位
    final newActive = slotFor(current);
    if (newActive != null && newActive != _active) {
      _active = newActive;
      _ensureActivePending = true;
      userPaused = false;
    }

    _maybeSchedule();
  }

  void _maybeSchedule() {
    if (_applyScheduled || disposed) return;
    if (!_ensureActivePending &&
        _pendingSaves.isEmpty &&
        !slots.any((slot) => slot.pendingOpen || slot._pendingStop)) {
      return;
    }
    _applyScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _applyScheduled = false;
      applyPending();
    });
  }

  /// 执行 reconcile 记录的装载 / 播放动作 (帧后调用)
  void applyPending() {
    if (disposed) return;

    // 保存队列变化时收集的进度
    unawaited(
      flushPendingSaves().catchError((Object e) {
        logger('Save short video progress failed: $e');
      }),
    );

    final active = slotFor(currentFeedIndex);

    // 活动槽位已就绪则立即开始播放 (用户主动暂停过则跳过)
    if (_ensureActivePending) {
      _ensureActivePending = false;
      if (active != null &&
          !active._busy &&
          !active._pendingStop &&
          !active.initializing &&
          active.error == null &&
          !userPaused) {
        playSlot(active);
      }
      // 兜底: 即将展示这条视频时再校正一次画面尺寸 (Android, 幂等)
      if (active != null) {
        unawaited(_syncVideoOutputSize(active, token: active.token));
      }
    }

    // 暂停其它槽位, 避免上一个视频继续出声
    if (active != null) {
      for (final slot in slots) {
        if (slot != active && slot.player.state.playing) {
          unawaited(slot.player.pause().catchError((_) {}));
        }
      }
    }
    _drainLoads();
  }

  /// Start playback and surface a backend refusal through the existing error
  /// overlay instead of silently leaving the feed black with no audio.
  void playSlot(ShortVideoSlot slot, {bool force = false}) {
    if (disposed ||
        slot != activeSlot ||
        userPaused ||
        slot.initializing ||
        (_pausedInBackground && !force)) {
      return;
    }
    final token = slot.token;
    final request = ++slot._playRequest;
    logger(
      'Short video play requested: file=${slot.loadedFile?.name}; '
      'feedIndex=${slot.feedIndex}; token=$token; '
      'playerPlaying=${slot.player.state.playing}',
    );
    unawaited(() async {
      try {
        await slot.player.play();
        if (disposed || request != slot._playRequest) return;
        if (token != slot.token ||
            slotFor(currentFeedIndex) != slot ||
            userPaused ||
            (_pausedInBackground && !force)) {
          await slot.player.pause().catchError((_) {});
          return;
        }
        logger(
          'Short video play succeeded: file=${slot.loadedFile?.name}; '
          'feedIndex=${slot.feedIndex}; token=$token',
        );
        slot.played = true;
        slot.error = null;
        slot.errorDetail = null;
        slot.errorIsRuntime = false;
        notifyListeners();
      } catch (error) {
        if (disposed ||
            request != slot._playRequest ||
            token != slot.token ||
            slotFor(currentFeedIndex) != slot) {
          return;
        }
        try {
          await slot.player.pause();
        } catch (pauseError) {
          logger('Pause player after play failure failed: $pauseError');
        }
        if (disposed ||
            request != slot._playRequest ||
            token != slot.token ||
            slotFor(currentFeedIndex) != slot) {
          return;
        }
        logger(
          'Short video play error: $error; file=${slot.loadedFile?.name}; '
          'feedIndex=${slot.feedIndex}; activeIndex=$currentFeedIndex',
        );
        slot.initializing = false;
        slot.error = error.toString();
        slot.errorDetail = error;
        slot.errorIsRuntime = false;
        notifyListeners();
      }
    }());
  }

  /// Start the current item first; speculation waits for its load to finish,
  /// including media_kit_video's controller output-ready wait (not a guaranteed
  /// new first frame on reused controllers). NativePlayer may serialize native
  /// commands globally; this only avoids additional waiting in the Dart pool.
  /// Count all busy slots before starting another speculative adjacent load.
  void _drainLoads() {
    if (disposed) return;
    for (final slot in slots) {
      if (slot._pendingStop && !slot._busy) _startStop(slot);
    }
    final active = slotFor(currentFeedIndex);
    if (active == null) return;
    if (active.pendingOpen && !active._busy && !active._pendingStop) {
      _startOpen(active);
    }
    if (!_preloadingEnabled ||
        active.initializing ||
        active.error != null ||
        slots.any((slot) => slot._busy)) {
      return;
    }
    for (final index in [currentFeedIndex + 1, currentFeedIndex - 1]) {
      final slot = slotFor(index);
      if (slot != null && slot.pendingOpen && !slot._pendingStop) {
        _startOpen(slot);
        return;
      }
    }
  }

  void _startOpen(ShortVideoSlot slot) {
    slot.pendingOpen = false;
    slot._busy = true;
    slot._hasMedia = true;
    unawaited(() async {
      try {
        await _openSlot(slot);
      } finally {
        slot._busy = false;
        _drainLoads();
      }
    }());
  }

  void _startStop(ShortVideoSlot slot) {
    slot._pendingStop = false;
    slot._busy = true;
    slot._stopping = true;
    unawaited(() async {
      try {
        // stop unloads the media/playlist but retains the reusable native player
        // and video output; full resource disposal remains the host's cleanup.
        await slot.player.stop();
        slot._hasMedia = false;
      } catch (e) {
        logger('Unload short video neighbour failed: $e');
      } finally {
        slot._stopping = false;
        slot._busy = false;
        if (!disposed) {
          notifyListeners();
          _drainLoads();
        }
      }
    }());
  }

  ShortVideoSlot? _pickReusable(Set<int> needed) {
    // A distant jump must not put the current item behind an old speculative
    // open/stop while another reusable slot could start immediately.
    for (final slot in slots) {
      if (slot.feedIndex == null && !slot._busy && !slot._pendingStop) {
        return slot;
      }
    }
    for (final slot in slots) {
      if (slot != _active &&
          !needed.contains(slot.feedIndex) &&
          !slot._busy &&
          !slot._pendingStop) {
        return slot;
      }
    }
    for (final slot in slots) {
      if (!needed.contains(slot.feedIndex) &&
          !slot._busy &&
          !slot._pendingStop) {
        return slot;
      }
    }
    // All candidates are busy: retain the pending target and wait for its slot.
    // 优先空闲槽位
    for (final slot in slots) {
      if (slot.feedIndex == null) return slot;
    }
    // 其次复用非活动且不再需要的槽位
    for (final slot in slots) {
      if (slot != _active && !needed.contains(slot.feedIndex)) return slot;
    }
    for (final slot in slots) {
      if (!needed.contains(slot.feedIndex)) return slot;
    }
    return null;
  }

  Future<void> _openSlot(ShortVideoSlot slot) async {
    final file = slot.loadedFile;
    if (file == null) return;

    final token = ++slot.token;
    slot.error = null;
    final previousErrors = slot.errorSubscription;
    slot.errorSubscription = null;
    if (previousErrors != null) {
      unawaited(
        previousErrors.cancel().catchError((Object error) {
          logger('Cancel old short video error stream failed: $error');
        }),
      );
    }
    if (disposed || token != slot.token) return;
    void listenForErrors() {
      slot.errorSubscription = slot.player.stream.error.listen((message) {
        if (disposed || token != slot.token) return;
        // stop()/复用槽位时的报错属于正在卸载的旧媒体，不能算到新视频头上。
        if (slot._stopping || slot._pendingStop) return;
        // 仍在播放说明画面/声音没有中断: mpv 的日志级 error 里既有真正的
        // 致命错误, 也有解码器/音频设备的瞬时告警; 能播的视频不要被一张
        // 「无法播放」卡片盖住, 更不能因为一条日志就作废当前 open。
        if (slot.player.state.playing) {
          logger('Short video backend error while playing (ignored): $message');
          return;
        }
        if (slot.played) {
          // 已经播放过 = 运行期中断: 保留媒体与进度, 卡片显示「播放中断」,
          // 重试只续播, 不重新 open (重建纹理会放大 media_kit 的纹理竞态)。
          slot.initializing = false;
          slot.error = message;
          slot.errorDetail = message;
          slot.errorIsRuntime = true;
          notifyListeners();
          return;
        }
        // 从未开始播放 = 装载失败: 作废本次 open, 界面给「无法播放」+ 重试。
        slot.token++;
        slot.initializing = false;
        slot.played = false;
        slot.error = message;
        slot.errorDetail = message;
        slot.errorIsRuntime = false;
        notifyListeners();
      });
    }

    try {
      logger(
        'Short video open start: file=${file.name}; '
        'feedIndex=${slot.feedIndex}; token=$token',
      );
      // 视频输出必须先于 open 就绪。
      // 播放器刚创建时 VideoController 的视频输出 (纹理 / 画面尺寸) 与 open 是
      // 并行初始化的; 若视频先打开, 包内基于 videoParams 的尺寸同步会因为视频
      // 输出还不存在而丢失, 之后画面一直按初始的 1x1 比例显示 —— 表现为
      // "短视频模式比例很奇怪", 切换视频或重进模式才恢复。这里显式等待。
      if (loadSlot != null) {
        listenForErrors();
        await loadSlot!(slot, file);
      } else {
        await _ensureVideoOutputReady(slot.controller);
        if (disposed || token != slot.token) return;

        // 先应用循环 / 倍速 / 音量等设置, 避免开始播放时短暂使用默认值
        final appState = useAppStore().state;
        await slot.player.setPlaylistMode(PlaylistMode.loop);
        await slot.player.setRate(appState.rate);
        await slot.player.setVolume(
          appState.isMuted ? 0 : appState.volume.toDouble(),
        );
        if (disposed || token != slot.token) return;

        // 一律以暂停方式打开: 由下面的显式 play() 决定是否开始播放。
        // 不能依赖 open(play: true) —— 打开是异步的, 若这期间退出短视频模式,
        // 视频仍会在装载完成后自动出声, 与新模式的播放器重叠 (操作过快时
        // "主模式和短视频模式同时出声" 的成因之一)。
        await applyReplayGain(slot.player, enabled: appState.replayGain);
        await ensurePlaybackTls(slot.player, file.uri);
        if (disposed || token != slot.token) return;
        listenForErrors();
        // open 必须有超时: 网络源卡在握手上时, 池里这个槽位会一直 _busy /
        // initializing, 预载与当前项一起卡住 (主播放界面对应的超时见
        // use_player_engine.dart)。超时按装载期失败处理, 界面给原因 + 重试。
        await slot.player
            .open(buildMedia(file), play: false)
            .timeout(
              isNetworkPlaybackSource(file.uri)
                  ? networkOpenTimeout
                  : localOpenTimeout,
            );
        if (disposed || token != slot.token) return;

        // 使用包提供的输出就绪等待（有超时）后再放行播放与邻项。
        // 此信号绑定 controller lifetime，复用槽位时不保证是新媒体首帧。
        logger(
          'Short video open completed: file=${file.name}; '
          'feedIndex=${slot.feedIndex}',
        );
        await waitForFirstFrame(slot.controller);
      }
      if (disposed || token != slot.token) return;

      // Windows: 暂停预载只报编码尺寸，显示尺寸要等解出一帧。若让它留到播放时
      // 才生效，共享的渲染线程会在画面已经可见时重建纹理 —— 连续切换时的
      // 闪黑 / 卡一下就是这么来的。只对预载的邻项做（当前项不额外等待）。
      if (Platform.isWindows && slotFor(currentFeedIndex) != slot) {
        final settled = await settleVideoOutput(
          slot.player,
          // 预载期间用户划到这一页，或这个槽位已经被重新分配给别人：
          // 立刻收手，别让预载优化变成等待。
          isBackground: () =>
              !disposed &&
              token == slot.token &&
              slotFor(currentFeedIndex) != slot,
        );
        if (disposed || token != slot.token) return;
        logger(
          'Short video size settled: file=${file.name}; '
          'feedIndex=${slot.feedIndex}; complete=$settled; '
          'videoParams=${slot.player.state.videoParams}',
        );
      }

      slot.initializing = false;
      logger(
        'Short video load ready: file=${file.name}; '
        'feedIndex=${slot.feedIndex}; activeIndex=$currentFeedIndex; '
        'duration=${slot.player.state.duration}; '
        'videoParams=${slot.player.state.videoParams}',
      );
      notifyListeners();

      // 兜底: 打开后校正一次视频输出尺寸 (Android, 幂等, 正常情况下是空操作)
      unawaited(_syncVideoOutputSize(slot, token: token, delay: true));

      // 已成为当前视频则开始播放 (用户主动暂停过 / 已被卸载则跳过)
      if (!userPaused &&
          slotFor(currentFeedIndex) == slot &&
          !_pausedInBackground) {
        playSlot(slot);
      }

      // 个别情况下 mpv 不上报 duration, 兜底轮询并主动刷新界面
      if (slot.player.state.duration == Duration.zero) {
        unawaited(_ensureSlotDuration(slot, token));
      }
    } catch (e) {
      logger(
        'Short video pool open error: $e; file=${file.name}; '
        'feedIndex=${slot.feedIndex}; token=$token',
      );
      if (!disposed && token == slot.token) {
        slot.initializing = false;
        slot.error = e.toString();
        // 装载期错误: 保留原始对象, 文案按「无法播放」显示, 并给出可读原因
        // (超时 / 文件不存在 / 网络 / 解码 ...)。
        slot.errorDetail = e;
        slot.errorIsRuntime = false;
        notifyListeners();
      }
    }
  }

  /// 重新装载一个失败的槽位 (界面上的"重试")。
  /// 只重置错误/装载标记, 真正的 open 仍走帧后调度, 不在 build 期间碰播放器。
  void reopen(ShortVideoSlot slot) {
    if (disposed) return;
    slot.error = null;
    slot.errorDetail = null;
    slot.errorIsRuntime = false;
    slot.initializing = true;
    slot.played = false;
    slot.pendingOpen = true;
    // 作废该槽位上一代正在飞的 open / 尺寸同步
    slot.token++;
    userPaused = false;
    // 立刻刷新界面 (收起错误卡片 / 显示加载指示)
    notifyListeners();
    _maybeSchedule();
  }

  /// 清除错误卡片 (运行期错误续播成功后调用), 不改变槽位的装载状态。
  void clearError(ShortVideoSlot slot) {
    if (disposed) return;
    if (slot.error == null && slot.errorDetail == null) return;
    slot.error = null;
    slot.errorDetail = null;
    slot.errorIsRuntime = false;
    notifyListeners();
  }

  /// 失败或超时交给装载错误处理。继续调用 setPlaylistMode 会再次无限等待输出初始化。
  Future<void> _ensureVideoOutputReady(VideoController controller) async {
    await controller.platform.future.timeout(const Duration(seconds: 2));
  }

  /// Android 兜底: 校正视频输出的画面尺寸。
  ///
  /// 正常情况下 [VideoController] 收到 videoParams 会自动同步尺寸; 但在
  /// "视频输出创建晚于 open" 等竞态下, 这次同步会丢失, 之后画面一直按初始的
  /// 1x1 比例显示 (表现为短视频模式比例很奇怪, 切换视频 / 重进模式才恢复)。
  /// 这里在装载完成后和即将展示时各补一次: 尺寸一致时原生侧会直接忽略,
  /// 因此重复调用是安全且几乎零成本的。
  Future<void> _syncVideoOutputSize(
    ShortVideoSlot slot, {
    required int token,
    bool delay = false,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      if (delay) {
        // 给包内的尺寸同步留出时间, 避免和它同时写入
        await Future<void>.delayed(const Duration(milliseconds: 600));
        if (disposed || token != slot.token) return;
      }
      // 仍在装载 (尺寸可能还是上一条视频的) 时跳过
      if (slot.initializing) return;

      final params = slot.player.state.videoParams;
      final dw = params.dw;
      final dh = params.dh;
      if (dw == null || dh == null || dw == 0 || dh == 0) return;

      // 与 media_kit 的 AndroidVideoController 保持一致: 90/270 度旋转时宽高互换
      final rotate = params.rotate ?? 0;
      final int width;
      final int height;
      if (rotate == 0 || rotate == 180) {
        width = dw;
        height = dh;
      } else {
        width = dh;
        height = dw;
      }

      final handle = await slot.player.handle;
      if (disposed || token != slot.token) return;
      await _videoOutputChannel.invokeMethod(
        'VideoOutputManager.SetSurfaceSize',
        {
          'handle': handle.toString(),
          'width': width.toString(),
          'height': height.toString(),
        },
      );
    } catch (e) {
      logger('Short video pool: sync video output size failed: $e');
    }
  }

  /// duration 兜底: 短时间内轮询同步状态, 拿到值后通知界面刷新
  Future<void> _ensureSlotDuration(ShortVideoSlot slot, int token) async {
    for (var attempt = 0; attempt < 4; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (disposed || token != slot.token) return;
      if (slot.player.state.duration != Duration.zero) {
        notifyListeners();
        return;
      }
      if (attempt == 1) {
        // 温和触发一次属性刷新 (跳到当前位置)
        unawaited(
          slot.player.seek(slot.player.state.position).catchError((_) {}),
        );
      }
    }
  }

  /// 收集槽位的播放进度 (在 reconcile 中调用, 帧后统一写入)
  void _collectSlotSave(ShortVideoSlot slot) {
    final file = slot.loadedFile;
    if (file == null || !slot.played || !canPersistPlaybackUri(file.uri)) {
      return;
    }

    final state = slot.player.state;
    if (state.duration == Duration.zero) return;

    _pendingSaves.add((
      file: file,
      position: state.position,
      duration: state.duration,
    ));
  }

  /// Includes already in-flight writes, so closing the window really waits.
  Future<void> flushPendingSaves() {
    final saves = List.of(_pendingSaves);
    _pendingSaves.clear();
    if (saves.isNotEmpty) {
      _saving = _saving
          .catchError((Object e) {
            logger('Previous short video save failed: $e');
          })
          .then((_) async {
            Object? firstError;
            StackTrace? firstStack;
            for (final save in saves) {
              try {
                await writeProgress(
                  Progress(
                    dateTime: DateTime.now().toUtc(),
                    position: save.position,
                    duration: save.duration,
                    file: save.file,
                  ),
                );
              } catch (e, stack) {
                // 单条失败不能丢掉同批其余视频的进度：继续写，最后再把
                // 第一个错误抛给调用方（关窗路径仍能感知失败）。
                firstError ??= e;
                firstStack ??= stack;
                logger('Short video progress save failed: $e');
              }
            }
            if (firstError != null) {
              Error.throwWithStackTrace(
                firstError,
                firstStack ?? StackTrace.current,
              );
            }
          });
    }
    return _saving;
  }

  Future<void> saveSlotProgress(ShortVideoSlot slot) {
    _collectSlotSave(slot);
    return flushPendingSaves();
  }

  /// 立即静音所有槽位 (模式切换前调用, 见 player_handoff.dart)。
  /// 销毁是异步的 (要等播放器初始化 / 锁), 先暂停才能保证不和新播放器同时出声。
  void silence() {
    for (final slot in slots) {
      if (slot.player.state.playing) {
        unawaited(slot.player.pause().catchError((_) {}));
      }
    }
  }

  @override
  void dispose() {
    disposed = true;
    for (final slot in slots) {
      slot.token++;
      unawaited(slot.errorSubscription?.cancel());
      if (slot.played) {
        unawaited(
          saveSlotProgress(slot).catchError((Object e) {
            logger('Save short video progress on dispose failed: $e');
          }),
        );
      }
      // 先立即静音, 再异步销毁
      if (slot.player.state.playing) {
        unawaited(slot.player.pause().catchError((_) {}));
      }
      unawaited(slot.player.dispose().catchError((_) {}));
    }
    // Reconcile may already have collected progress and cleared played. Its
    // scheduled frame may never arrive when the host is disposed immediately.
    unawaited(
      flushPendingSaves().catchError((Object e) {
        logger('Flush short video progress on dispose failed: $e');
      }),
    );
    super.dispose();
  }
}
