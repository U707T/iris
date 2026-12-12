import 'package:iris/l10n/app_localizations.dart';
import 'package:iris/models/store/play_queue_state.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_play_queue_store.dart';

/// 「导入 N 条」的提示文案：备份里有坏条目时明确写出跳过了多少条，
/// 而不是让用户以为备份里的条目全进来了（[dropped] 为 0 时保持原文案）。
String backupImportedMessage(
  AppLocalizations t, {
  required int count,
  int dropped = 0,
}) => dropped > 0
    ? t.backup_imported_dropped(count, dropped)
    : t.backup_imported(count);

/// 把导入结果写进播放队列（对话框里选完「替换 / 合并」之后）。
///
/// [replace] 时顺手关掉随机播放：备份里存的是文件原始顺序，没有「随机顺序」
/// 这层语义；继续挂着随机图标会让用户以为导入的顺序被洗过，而下次开关随机
/// 又会把这份顺序当成未洗牌状态再排一遍。与「从文件夹打开文件」同口径。
Future<void> applyQueueImport(
  PlayQueueState next, {
  required bool replace,
}) async {
  await usePlayQueueStore().update(
    playQueue: next.playQueue,
    index: next.currentIndex,
  );
  if (replace) {
    await useAppStore().updateShuffle(false);
  }
}
