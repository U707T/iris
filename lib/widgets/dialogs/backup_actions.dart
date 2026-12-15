import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:iris/l10n/app_localizations.dart';
import 'package:iris/models/file.dart';
import 'package:iris/models/store/history_state.dart';
import 'package:iris/models/store/play_queue_state.dart';
import 'package:iris/store/use_history_store.dart';
import 'package:iris/store/use_play_queue_store.dart';
import 'package:iris/utils/get_localizations.dart';
import 'package:iris/utils/logger.dart';
import 'package:iris/utils/queue_backup.dart';
import 'package:iris/utils/queue_import.dart';
import 'package:material_ui/material_ui.dart';

/// 队列面板标题栏的「备份」菜单（导出 JSON / 导出 M3U8 / 导入备份）。
///
/// 面板本身只有「清空 / 删除」，坏档或换机时没有任何备份路径；这里与
/// 「设置 → 关于」里的备份入口共用同一套动作（`exportPlayQueue` /
/// `importBackup`），行为不会两处漂移。
enum QueueBackupAction { exportJson, exportM3u8, importBackup }

class QueueBackupMenu extends StatelessWidget {
  const QueueBackupMenu({super.key});

  @override
  Widget build(BuildContext context) {
    final t = getLocalizations(context);

    return PopupMenuButton<QueueBackupAction>(
      tooltip: t.backup,
      icon: const Icon(Icons.save_alt_rounded, size: 20),
      onSelected: (action) async {
        switch (action) {
          case QueueBackupAction.exportJson:
            await exportPlayQueue(context, asM3u8: false);
            break;
          case QueueBackupAction.exportM3u8:
            await exportPlayQueue(context, asM3u8: true);
            break;
          case QueueBackupAction.importBackup:
            await importBackup(context);
            break;
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: QueueBackupAction.exportJson,
          child: Text(t.export_play_queue),
        ),
        PopupMenuItem(
          value: QueueBackupAction.exportM3u8,
          child: Text(t.export_queue_m3u8),
        ),
        PopupMenuItem(
          value: QueueBackupAction.importBackup,
          child: Text(t.import_backup),
        ),
      ],
    );
  }
}

/// 导出播放队列：JSON 备份可回灌，M3U8 可给 VLC / mpv 直接用。
Future<void> exportPlayQueue(
  BuildContext context, {
  required bool asM3u8,
}) async {
  final t = getLocalizations(context);
  final store = usePlayQueueStore();
  await store.ready;
  final state = store.state;
  if (!context.mounted) return;

  if (asM3u8 && m3u8EntryCount(state) == 0) {
    // M3U8 跳过 content:// 与空 URI：全被跳过时导出一个只有头的文件没有意义。
    _notify(context, t.backup_queue_empty);
    return;
  }
  if (!asM3u8 && state.playQueue.isEmpty) {
    _notify(context, t.backup_queue_empty);
    return;
  }

  final suffix = _timestampSuffix(DateTime.now());
  await _saveText(
    context,
    fileName: asM3u8 ? 'iris-queue-$suffix.m3u8' : 'iris-queue-$suffix.json',
    content: asM3u8 ? encodePlayQueueM3u8(state) : encodePlayQueueBackup(state),
    extension: asM3u8 ? 'm3u8' : 'json',
    mimeType: asM3u8 ? 'audio/x-mpegurl' : 'application/json',
    dialogTitle: asM3u8 ? t.export_queue_m3u8 : t.export_play_queue,
  );
}

/// 导出播放历史（JSON，可回灌）。
Future<void> exportPlayHistory(BuildContext context) async {
  final t = getLocalizations(context);
  final store = useHistoryStore();
  await store.ready;
  final state = store.state;
  if (!context.mounted) return;
  if (state.history.isEmpty) {
    _notify(context, t.backup_history_empty);
    return;
  }

  final suffix = _timestampSuffix(DateTime.now());
  await _saveText(
    context,
    fileName: 'iris-history-$suffix.json',
    content: encodePlayHistoryBackup(state),
    extension: 'json',
    mimeType: 'application/json',
    dialogTitle: t.export_play_history,
  );
}

/// 导入备份：自动识别队列 / 历史 JSON 备份与 m3u / m3u8 播放列表。
///
/// 队列导入必须二次确认，并支持「合并到末尾」——直接覆盖当前队列对用户来说
/// 是不可逆的（旧队列没有别的副本）。
Future<void> importBackup(BuildContext context) async {
  final t = getLocalizations(context);

  final PlatformFile? picked;
  try {
    picked = await FilePicker.pickFile(
      dialogTitle: t.import_backup,
      type: FileType.custom,
      allowedExtensions: const ['json', 'm3u', 'm3u8'],
    );
  } catch (e) {
    logger('Choosing backup file failed: $e');
    if (context.mounted) _notify(context, t.backup_unrecognized);
    return;
  }
  if (picked == null) return;

  final BackupContent content;
  try {
    final bytes = await picked.readAsBytes();
    content = decodeBackupContent(utf8.decode(bytes, allowMalformed: true));
  } catch (e) {
    logger('Reading backup failed: $e');
    if (context.mounted) _notify(context, t.backup_unrecognized);
    return;
  }
  if (!context.mounted) return;

  switch (content) {
    case PlayQueueBackup(:final state, :final droppedEntries):
      await _importQueue(context, state, t, dropped: droppedEntries);
      break;
    case PlayHistoryBackup(:final state, :final droppedEntries):
      await _importHistory(context, state, t, dropped: droppedEntries);
      break;
    case PlaylistBackup(:final files):
      await _importQueue(
        context,
        PlayQueueState(
          playQueue: [
            for (var i = 0; i < files.length; i++)
              PlayQueueItem(file: files[i], index: i),
          ],
          // m3u / m3u8 没有「当前播放条目」语义：从第一条开始是可接受的默认。
          currentIndex: 0,
        ),
        t,
      );
      break;
  }
}

enum _ImportMode { replace, merge }

Future<void> _importQueue(
  BuildContext context,
  PlayQueueState imported,
  AppLocalizations t, {
  int dropped = 0,
}) async {
  final store = usePlayQueueStore();
  await store.ready;
  if (!context.mounted) return;
  if (imported.playQueue.isEmpty) {
    // 整份都读不出来时不弹对话框：没有可导入的条目，说清跳过了多少条即可。
    _notify(
      context,
      dropped > 0 ? t.backup_import_dropped(dropped) : t.backup_queue_empty,
    );
    return;
  }

  final current = store.state;
  final mode = await showDialog<_ImportMode>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(t.backup_import_title),
      content: Text(
        dropped > 0
            ? '${t.backup_import_queue_message(imported.playQueue.length, current.playQueue.length)}\n\n'
                  '${t.backup_import_dropped(dropped)}'
            : t.backup_import_queue_message(
                imported.playQueue.length,
                current.playQueue.length,
              ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(t.cancel)),
        TextButton(
          onPressed: () => Navigator.pop(ctx, _ImportMode.merge),
          child: Text(t.backup_import_merge),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, _ImportMode.replace),
          child: Text(t.backup_import_replace),
        ),
      ],
    ),
  );
  if (mode == null) return;

  // 对话框打开期间自动连播 / 外部 Intent 仍可能改写队列：以确认时的最新
  // 状态做合并，不用弹窗前的旧快照覆盖播放进度或新文件。
  final latest = store.state;
  final next = mode == _ImportMode.replace
      ? imported
      : mergePlayQueueImport(current: latest, imported: imported);
  await applyQueueImport(next, replace: mode == _ImportMode.replace);
  if (!context.mounted) return;
  _notify(
    context,
    backupImportedMessage(
      t,
      count: imported.playQueue.length,
      dropped: dropped,
    ),
  );
}

Future<void> _importHistory(
  BuildContext context,
  HistoryState imported,
  AppLocalizations t, {
  int dropped = 0,
}) async {
  final store = useHistoryStore();
  await store.ready;
  if (!context.mounted) return;
  if (imported.history.isEmpty) {
    _notify(
      context,
      dropped > 0 ? t.backup_import_dropped(dropped) : t.backup_history_empty,
    );
    return;
  }

  final mode = await showDialog<_ImportMode>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(t.backup_import_title),
      content: Text(
        dropped > 0
            ? '${t.backup_import_history_message(imported.history.length, store.state.history.length)}\n\n'
                  '${t.backup_import_dropped(dropped)}'
            : t.backup_import_history_message(
                imported.history.length,
                store.state.history.length,
              ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(t.cancel)),
        TextButton(
          onPressed: () => Navigator.pop(ctx, _ImportMode.merge),
          child: Text(t.backup_import_merge),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, _ImportMode.replace),
          child: Text(t.backup_import_replace),
        ),
      ],
    ),
  );
  if (mode == null) return;

  final total = await store.restore(
    imported.history,
    merge: mode == _ImportMode.merge,
  );
  if (!context.mounted) return;
  _notify(context, backupImportedMessage(t, count: total, dropped: dropped));
}

Future<void> _saveText(
  BuildContext context, {
  required String fileName,
  required String content,
  required String extension,
  required String mimeType,
  required String dialogTitle,
}) async {
  final t = getLocalizations(context);
  try {
    final uri = await FilePicker.saveFile(
      fileName: fileName,
      bytes: Uint8List.fromList(utf8.encode(content)),
      mimeType: mimeType,
      dialogTitle: dialogTitle,
      type: FileType.custom,
      allowedExtensions: [extension],
    );
    // null = 用户在系统对话框里取消，不需要任何提示。
    if (uri == null || !context.mounted) return;
    _notify(context, t.backup_saved);
  } catch (e) {
    logger('Saving backup failed: $e');
    if (context.mounted) _notify(context, t.backup_failed('$e'));
  }
}

void _notify(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 3),
        behavior: SnackBarBehavior.floating,
      ),
    );
}

/// `20261206-1530`：备份文件名里带上本地时间，避免覆盖上一次备份。
String _timestampSuffix(DateTime now) {
  final local = now.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.year}${two(local.month)}${two(local.day)}-'
      '${two(local.hour)}${two(local.minute)}';
}
