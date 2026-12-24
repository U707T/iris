import 'dart:async';

import 'package:iris/hooks/player/playback_history.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:iris/models/file.dart';
import 'package:iris/models/progress.dart';
import 'package:iris/store/use_history_store.dart';
import 'package:iris/utils/logger.dart';
import 'package:media_kit/media_kit.dart';

/// 播放进度：切换文件 / 退出时保存，打开时恢复。
///
/// - 保存用 cleanup 里的**旧闭包**，拿到的就是旧文件的 file（与原实现一致）；
/// - 每次**成功装载**只决策一次（duration 会多次变化，不能反复 seek）；
/// - 尚未就绪时不动恢复标记：旧媒体的时长不能作为新项已装载的依据，
///   而"运行期错误 -> 清错重试"也不是重新装载，不能重放恢复。
Future<void> Function() usePlayerProgress({
  required Player player,
  required FileItem? file,
  required int entryIndex,
  required bool isReady,
  required bool Function() ownsCurrentMedia,
  required Duration duration,
  required bool alwaysPlayFromBeginning,
  required Map<String, Progress> history,
  int loadGeneration = 0,
}) {
  // 恢复去重的键是「条目 + 成功装载代次」，不是"此刻是否就绪"。
  //
  // 以前在 `!isReady` 时清掉标记: 运行期错误（后端 error 流）会让 isReady
  // 短暂变 false，用户点「重试」（只清错误、不重新 open）后 isReady 再次变
  // true，这里就把当前进度当成"旧进度"，又 seek 回历史位置。
  // 代次只在真正装载成功时前进，所以清错重试不会重放恢复。
  final restoredProgressKey = useRef<(FileItem?, int, int)?>(null);

  Future<void> saveProgress() async {
    // The shared player may still expose the previous entry during a slow open.
    // Read ownership now: this closure can outlive its initial unready build.
    if (!ownsCurrentMedia()) return;
    // No persistable grant is recorded on FileItem: content URIs are session-only.
    if (file != null && !canPersistPlaybackUri(file.uri)) return;

    if (file != null && player.state.duration != Duration.zero) {
      logger(
        'Save progress: ${file.name}, position: ${player.state.position}, duration: ${player.state.duration}',
      );
      await savePlaybackHistory(
        Progress(
          dateTime: DateTime.now().toUtc(),
          position: player.state.position,
          duration: player.state.duration,
          file: file,
        ),
      );
    }
  }

  // 切换文件 / 卸载时保存上一条的进度
  // (cleanup 捕获的是注册时的旧 file, 正好是要保存的那一条)
  useEffect(() {
    return () {
      unawaited(
        saveProgress().catchError((Object error) {
          logger('Save progress on cleanup failed: $error');
        }),
      );
    };
  }, [file, entryIndex]);

  useEffect(() {
    () async {
      if (!isReady || duration == Duration.zero) return;
      if (file == null) return;

      // history 是异步读盘的: 没读完就下结论 (认为"没有历史") 会把续播
      // 丢掉。读完时 store 的 history 会变化并再次触发本 effect。
      if (!useHistoryStore().isLoaded) return;

      // 每次成功装载只决策一次: 先占位, 再判断是否恢复 ——
      // 否则播放中保存历史 (打开弹层会 saveProgress) 会让这里再跑一次,
      // 把当前进度当成"旧进度"再 seek 回去。
      final key = (file, entryIndex, loadGeneration);
      if (restoredProgressKey.value == key) return;
      restoredProgressKey.value = key;

      final progress = history[file.getID()];
      if (progress == null || alwaysPlayFromBeginning) return;

      final remaining =
          progress.duration.inMilliseconds - progress.position.inMilliseconds;
      if (remaining <= 5000) return;

      logger(
        'Resume progress: ${file.name} position: ${progress.position} duration: ${progress.duration}',
      );
      await player.seek(progress.position);
    }();
    return;
    // duration 会多次变化 (探测 / 变分辨率); history 用于等待异步读盘完成;
    // loadGeneration 用于区分"同一项重新装载成功"与"同一次装载里的错误恢复"。
  }, [file, entryIndex, isReady, duration, history, loadGeneration]);

  return saveProgress;
}
