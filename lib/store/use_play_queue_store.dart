import 'dart:io';
import 'dart:math';

import 'package:flutter_zustand/flutter_zustand.dart';
import 'package:iris/models/file.dart';
import 'package:iris/models/storages/local.dart';
import 'package:iris/models/store/play_queue_state.dart';
import 'package:iris/store/persistence/json_persistence.dart';
import 'package:iris/store/persistence/key_value_store.dart';
import 'package:iris/store/persistent_store.dart';
import 'package:iris/store/state_decoders.dart';
import 'package:iris/globals.dart' as globals;
import 'package:iris/store/use_app_store.dart';
import 'package:iris/utils/check_content_type.dart';
import 'package:iris/utils/get_shuffle_play_queue.dart';
import 'package:iris/utils/logger.dart';
import 'package:iris/utils/platform.dart';
import 'package:iris/utils/queue_persistence.dart';
import 'package:saf_util/saf_util.dart';

class PlayQueueStore extends PersistentStore<PlayQueueState> {
  PlayQueueStore({JsonPersistence<PlayQueueState>? persistence})
    : super(
        PlayQueueState(),
        persistence ??
            JsonPersistence<PlayQueueState>(
              store: FileKeyValueStore(),
              legacyStore: SecureKeyValueStore.instance,
              legacyKey: 'playQueue_state',
              key: 'playQueue_state',
              fromJson: decodePlayQueueState,
              toJson: (state) => state.toJson(),
            ),
      );

  /// 播放队列 store 复用父类的「先归档坏档再重置」实现。
  @override
  Future<List<String>> resetFailedState() => super.resetFailedState();

  // retryLoad 和 dispose 也可能直接保存内存状态。
  @override
  Future<void> save(PlayQueueState state) async {
    final snapshot = persistedQueueState(state);
    if (snapshot != null) await super.save(snapshot);
  }

  /// 统一落盘入口: update / updateCurrentIndex / add / remove 必须走同一判定,
  /// 否则会出现"索引被存了、队列却没存"的错位 (重启后索引指向不存在的条目)。
  ///
  /// 具体策略见 [persistedQueueState]: 混合队列只剔除 content:// 条目,
  /// 而不是整份丢弃; 删除路径见 [remove] 的落盘判定。
  Future<void> _saveQueue({bool keepPreviousWhenEmpty = true}) async {
    if (!isLoaded) await ready;
    final snapshot = persistedQueueState(
      state,
      keepPreviousWhenEmpty: keepPreviousWhenEmpty,
    );
    if (snapshot == null) return;
    await super.save(snapshot);
  }

  Future<void> update({
    required List<PlayQueueItem> playQueue,
    int? index,
  }) async {
    if (!isLoaded) await ready;
    set(
      state.copyWith(
        playQueue: playQueue,
        currentIndex: index ?? state.currentIndex,
      ),
    );
    await _saveQueue();
  }

  Future<void> updateCurrentIndex(int index) async {
    if (!isLoaded) await ready;
    set(state.copyWith(currentIndex: index));
    await _saveQueue();
  }

  Future<void> add(List<FileItem> files) async {
    if (!isLoaded) await ready;
    if (files.isEmpty) return;
    final int maxIndex = state.playQueue.isEmpty
        ? -1
        : state.playQueue.map((e) => e.index).reduce(max);
    final int startIndex = maxIndex + 1;

    final List<PlayQueueItem> playQueue = files
        .asMap()
        .entries
        .map(
          (entry) =>
              PlayQueueItem(file: entry.value, index: startIndex + entry.key),
        )
        .toList();

    // 「停止」态（Ctrl+C 关闭当前媒体后 currentIndex = -1，队列保留）下再
    // 「加入播放队列」时，界面原本会一直停在空态、看起来像点了没反应。
    // 这里让队列里不再有当前项时选中本次新增的第一条：只是选中并显示，
    // 是否立即播放沿用 AppState.autoPlay（Ctrl+C 已置 false）。
    final int selectedIndex =
        state.playQueue.indexWhere((item) => item.index == state.currentIndex) <
            0
        ? startIndex
        : state.currentIndex;

    set(
      state.copyWith(
        playQueue: [...state.playQueue, ...playQueue],
        currentIndex: selectedIndex,
      ),
    );
    await _saveQueue();
  }

  Future<void> remove(PlayQueueItem item) async {
    if (!isLoaded) await ready;
    final index = state.playQueue.indexOf(item);
    if (index < 0) return;
    if (state.playQueue.length <= 1) {
      set(state.copyWith(playQueue: [], currentIndex: 0));
    } else {
      if (state.playQueue[index].index == state.currentIndex) {
        if (index + 1 < state.playQueue.length) {
          set(
            state.copyWith(
              playQueue: [...state.playQueue]..remove(item),
              currentIndex: state.playQueue[index + 1].index,
            ),
          );
        } else {
          set(
            state.copyWith(
              playQueue: [...state.playQueue]..remove(item),
              currentIndex: state.playQueue[index - 1].index,
            ),
          );
        }
      } else {
        set(state.copyWith(playQueue: [...state.playQueue]..remove(item)));
      }
    }
    // 删除路径的落盘判定:
    // - 删掉的是可恢复项 (本地 / 网络): 剩下的 SAF 条目不能落盘, 这时必须
    //   写空快照, 否则刚删掉的本地条目会在重启后复活;
    // - 删掉只是会话级 (SAF) 条目: 这份临时队列本来就没落盘, 删它不该把
    //   上一个真正的队列快照 (例如打开 SAF 之前的那份队列) 冲成空。
    final removedRestorable = !isSessionOnlyUri(item.file.uri);
    final hasRestorable = state.playQueue.any(
      (entry) => !isSessionOnlyUri(entry.file.uri),
    );
    if (!removedRestorable && !hasRestorable) return;
    await _saveQueue(keepPreviousWhenEmpty: !removedRestorable);
  }

  Future<void> previous() async {
    if (!isLoaded) await ready;
    // 空队列时 `.last` 会抛 StateError, 而这里是从按键回调 / 媒体键进来的,
    // 异常会直接冒到 UI 层 (删光队列后按 Ctrl + ← 就崩)。
    final playQueue = state.playQueue;
    if (playQueue.isEmpty) return;

    final int currentPlayIndex = playQueue.indexWhere(
      (element) => element.index == state.currentIndex,
    );
    if (currentPlayIndex <= 0) {
      await updateCurrentIndex(playQueue.last.index);
    } else {
      await updateCurrentIndex(playQueue[currentPlayIndex - 1].index);
    }
  }

  Future<void> next() async {
    if (!isLoaded) await ready;
    final playQueue = state.playQueue;
    if (playQueue.isEmpty) return;

    final int currentPlayIndex = playQueue.indexWhere(
      (element) => element.index == state.currentIndex,
    );
    if (currentPlayIndex >= playQueue.length - 1) {
      await updateCurrentIndex(playQueue.first.index);
    } else {
      await updateCurrentIndex(playQueue[currentPlayIndex + 1].index);
    }
  }

  Future<void> shuffle() async {
    if (!isLoaded) await ready;
    await update(
      playQueue: getShufflePlayQueue(state.playQueue, state.currentIndex),
      index: state.currentIndex,
    );
  }

  Future<void> sort() async {
    if (!isLoaded) await ready;
    await update(
      playQueue: [...state.playQueue]
        ..sort((a, b) => a.index.compareTo(b.index)),
      index: state.currentIndex,
    );
  }

  @override
  Future<PlayQueueState?> load() async {
    logger('Loading PlayQueueState');
    try {
      if (isDesktop && globals.arguments.isNotEmpty) {
        String uri = globals.arguments[0];
        // 在线播放
        if (RegExp(r'^(http://|https://)').hasMatch(uri)) {
          final state = PlayQueueState(
            playQueue: [
              PlayQueueItem(
                // 命令行 / Intent 直接给 URL: 扩展名能看出类型就按它来,
                // 看不出来时仍按视频处理（与「打开链接」一致）
                file: fileItemFromUri(uri, fallback: ContentType.video),
                index: 0,
              ),
            ],
            currentIndex: 0,
          );
          // 显式打开 (命令行 / Intent): 标记给 AppState.load 用, 避免
          // 两个 store 的加载顺序把 autoPlay 冲掉。见 globals.autoPlayOnLaunch。
          globals.autoPlayOnLaunch = true;
          await useAppStore().updateAutoPlay(true);
          await useAppStore().updateShuffle(false);
          await persistence.save(state);
          return state;
        }

        // 本地播放
        final filePath = uri;
        if (isMediaFile(filePath)) {
          final state = await getLocalPlayQueue(filePath);
          if (state != null && state.playQueue.isNotEmpty) {
            // 显式打开 (命令行 / Intent): 标记给 AppState.load 用, 避免
            // 两个 store 的加载顺序把 autoPlay 冲掉。见 globals.autoPlayOnLaunch。
            globals.autoPlayOnLaunch = true;
            await useAppStore().updateAutoPlay(true);
            await useAppStore().updateShuffle(false);
            await persistence.save(state);
            return state;
          }
        }
      }

      final uri = globals.initUri;

      // Android
      if (uri != null && Platform.isAndroid) {
        final file = await SafUtil().documentFileFromUri(uri, false);
        if (file != null) {
          // 显式打开 (命令行 / Intent): 标记给 AppState.load 用, 避免
          // 两个 store 的加载顺序把 autoPlay 冲掉。见 globals.autoPlayOnLaunch。
          globals.autoPlayOnLaunch = true;
          await useAppStore().updateAutoPlay(true);
          await useAppStore().updateShuffle(false);
          final state = PlayQueueState(
            playQueue: [
              PlayQueueItem(
                file: fileItemFromUri(
                  file.uri,
                  name: file.name,
                  size: file.length,
                ),
                index: 0,
              ),
            ],
            currentIndex: 0,
          );
          final snapshot = persistedQueueState(state);
          if (snapshot != null) await persistence.save(snapshot);
          return state;
        }
      }
    } catch (e) {
      // 外部打开参数损坏时退回上次保存的队列，而不是把队列当成空。
      logger('Error handling launch target: $e');
    }

    return loadPersisted();
  }
}

PlayQueueStore usePlayQueueStore() => create(() => PlayQueueStore());
