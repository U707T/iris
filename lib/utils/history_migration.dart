import 'package:iris/models/file.dart';
import 'package:iris/models/progress.dart';
import 'package:iris/models/store/history_state.dart';

/// 把旧版历史的键（`storageId:uri`）迁移成 [FileItem.getID] 的规范化键，
/// 并合并指向同一个文件的重复记录（保留 `dateTime` 较新的一条）。
///
/// 旧版本同一个文件经不同入口打开会得到不同的键：应用内浏览（自定义存储 id）
/// 与拖放 / 外部打开 / 命令行（`storageId = local`）各存一条，续播点因此丢失，
/// 还挤占 300 条上限的名额。这里在**读取时**合并一次（幂等，不需要立即回写：
/// 下一次正常保存历史时会以新键落盘）。
HistoryState migrateHistoryKeys(HistoryState state) {
  if (state.history.isEmpty) return state;

  final Map<String, Progress> merged = {};
  var changed = false;
  for (final entry in state.history.entries) {
    final Progress progress = entry.value;
    final String key = progress.file.getID();
    if (key != entry.key) changed = true;

    final Progress? existing = merged[key];
    if (existing == null) {
      merged[key] = progress;
      continue;
    }
    changed = true;
    if (progress.dateTime.isAfter(existing.dateTime)) {
      merged[key] = progress;
    }
  }

  if (!changed) return state;
  return state.copyWith(history: merged);
}
