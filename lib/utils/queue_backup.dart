import 'dart:convert';

import 'package:iris/models/file.dart';
import 'package:iris/models/store/history_state.dart';
import 'package:iris/models/store/play_queue_state.dart';
import 'package:iris/store/state_decoders.dart';
import 'package:iris/utils/check_content_type.dart';
import 'package:iris/utils/queue_persistence.dart';

/// 播放队列 / 历史备份的格式标记。
///
/// 队列与历史平时只存在于应用数据目录的 `*.json` 里：坏档时（归档后）只能
/// 重置，换机 / 重装也没有「先备份再恢复」的路径。这里只定义**可回灌**的
/// 文本格式，文件选择与落盘交给 `widgets/dialogs/backup_actions.dart`。
const String playQueueBackupFormat = 'iris.play-queue';
const String playHistoryBackupFormat = 'iris.play-history';
const int backupFormatVersion = 1;

/// 备份文件里的空行 / 损坏内容不当作错误，整份无法识别才算。
const String unrecognizedBackupMessage = 'Unrecognized backup file';

String encodePlayQueueBackup(PlayQueueState state, {DateTime? exportedAt}) =>
    _encode(playQueueBackupFormat, state.toJson(), exportedAt);

String encodePlayHistoryBackup(HistoryState state, {DateTime? exportedAt}) =>
    _encode(playHistoryBackupFormat, state.toJson(), exportedAt);

String _encode(
  String format,
  Map<String, dynamic> data,
  DateTime? exportedAt,
) => const JsonEncoder.withIndent('  ').convert({
  'format': format,
  'version': backupFormatVersion,
  'exportedAt': (exportedAt ?? DateTime.now()).toUtc().toIso8601String(),
  'data': data,
});

/// 导出为 M3U8：`#EXTM3U` 头 + 每行一个文件 URI，VLC / mpv 可以直接打开。
///
/// content:// （SAF）是会话级授权，导出后在别的应用 / 别的会话里打不开，
/// 与落盘规则保持一致直接跳过；含换行的 URI 会破坏行结构，也跳过。
String encodePlayQueueM3u8(PlayQueueState state) {
  final lines = <String>['#EXTM3U'];
  for (final item in state.playQueue) {
    final uri = item.file.uri;
    if (uri.isEmpty || isSessionOnlyUri(uri)) continue;
    if (uri.contains('\n') || uri.contains('\r')) continue;
    lines.add(uri);
  }
  return '${lines.join('\n')}\n';
}

/// M3U8 里可导出的条目数（0 表示只有头，导出没有意义）。
int m3u8EntryCount(PlayQueueState state) {
  final content = encodePlayQueueM3u8(state);
  return content
      .split('\n')
      .where((line) => line.trim().isNotEmpty && !line.startsWith('#'))
      .length;
}

/// 「合并到末尾」：保留当前队列，备份条目接在后面，索引从当前最大值 +1 起。
///
/// 当前队列里没有选中项（停止态 `currentIndex = -1`）时选中本次导入的第一条，
/// 与 `PlayQueueStore.add()` 的行为一致：导入后界面不会一直停在空态。
PlayQueueState mergePlayQueueImport({
  required PlayQueueState current,
  required PlayQueueState imported,
}) {
  if (imported.playQueue.isEmpty) return current;
  if (current.playQueue.isEmpty) return imported;

  final int start =
      current.playQueue
          .map((item) => item.index)
          .reduce((a, b) => a > b ? a : b) +
      1;
  final appended = [
    for (var i = 0; i < imported.playQueue.length; i++)
      PlayQueueItem(file: imported.playQueue[i].file, index: start + i),
  ];
  final bool hasCurrent = current.playQueue.any(
    (item) => item.index == current.currentIndex,
  );
  return current.copyWith(
    playQueue: [...current.playQueue, ...appended],
    currentIndex: hasCurrent ? current.currentIndex : start,
  );
}

/// 导入内容的识别结果。
sealed class BackupContent {
  const BackupContent();
}

/// 队列备份（JSON）。[droppedEntries] 是解码时丢弃的坏条目数。
class PlayQueueBackup extends BackupContent {
  const PlayQueueBackup(this.state, {this.droppedEntries = 0});

  final PlayQueueState state;
  final int droppedEntries;
}

/// 历史备份（JSON）。[droppedEntries] 是解码时丢弃的坏记录数。
class PlayHistoryBackup extends BackupContent {
  const PlayHistoryBackup(this.state, {this.droppedEntries = 0});

  final HistoryState state;
  final int droppedEntries;
}

/// m3u / m3u8 播放列表：只有文件，没有「当前播放条目」语义。
class PlaylistBackup extends BackupContent {
  const PlaylistBackup(this.files);

  final List<FileItem> files;
}

/// 解析导入文件：JSON 备份（队列 / 历史）或 m3u / m3u8 播放列表。
///
/// 队列备份复用 [decodePlayQueueState] 的逐条解码规则（坏条目只丢自己），
/// 所以旧版本导出的备份也能导入。无法识别时抛 [FormatException]。
BackupContent decodeBackupContent(String content) {
  final text = content.trim();
  if (text.isEmpty) throw const FormatException(unrecognizedBackupMessage);

  Object? decoded;
  try {
    decoded = jsonDecode(text);
  } catch (_) {
    decoded = null;
  }
  if (decoded is Map) {
    return _decodeJsonBackup(Map<String, dynamic>.from(decoded));
  }

  // 不是 JSON：按 m3u / m3u8 播放列表处理（VLC / mpv 导出的也认）。
  final files = _decodePlaylist(text);
  if (files.isEmpty) throw const FormatException(unrecognizedBackupMessage);
  return PlaylistBackup(files);
}

BackupContent _decodeJsonBackup(Map<String, dynamic> map) {
  final format = map['format'];
  if (format is String) {
    final rawData = map['data'];
    if (rawData is! Map) throw const FormatException(unrecognizedBackupMessage);
    final data = Map<String, dynamic>.from(rawData);
    if (format == playQueueBackupFormat) return _queueBackup(data);
    if (format == playHistoryBackupFormat) return _historyBackup(data);
    throw const FormatException(unrecognizedBackupMessage);
  }

  // 兼容没有 format 包裹的裸状态（旧版本手工备份 / 直接拷贝的落盘 JSON），
  // 以及当前版本 JsonPersistence 落盘的 {schema, data} 外壳。
  final rawData = map['data'];
  final payload = map.containsKey('schema') && rawData is Map
      ? Map<String, dynamic>.from(rawData)
      : map;
  if (payload.containsKey('playQueue')) return _queueBackup(payload);
  if (payload.containsKey('history')) return _historyBackup(payload);

  throw const FormatException(unrecognizedBackupMessage);
}

PlayQueueBackup _queueBackup(Map<String, dynamic> data) {
  final state = decodePlayQueueState(data);
  final raw = data['playQueue'];
  final int requested = raw is List ? raw.length : 0;
  return PlayQueueBackup(
    state,
    droppedEntries: requested > state.playQueue.length
        ? requested - state.playQueue.length
        : 0,
  );
}

PlayHistoryBackup _historyBackup(Map<String, dynamic> data) {
  final state = decodeHistoryState(data);
  final raw = data['history'];
  final int requested = raw is Map ? raw.length : 0;
  return PlayHistoryBackup(
    state,
    droppedEntries: requested > state.history.length
        ? requested - state.history.length
        : 0,
  );
}

List<FileItem> _decodePlaylist(String content) {
  final files = <FileItem>[];
  final seen = <String>{};

  for (final rawLine in const LineSplitter().convert(content)) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;

    final uri = Uri.tryParse(line);
    final path = uri != null && uri.scheme == 'file' ? uri.toFilePath() : line;

    // 只导入能看出媒体类型的行：m3u 里也常有网页链接 / 字幕 / 封面。
    if (mediaTypeOf(path) == ContentType.other) continue;
    if (!seen.add(path)) continue;

    files.add(fileItemFromUri(path, name: _playlistEntryName(path)));
  }
  return files;
}

/// m3u / m3u8 条目的显示名。
///
/// 播放列表是跨平台传的：Windows 导出的 `D:\v\ep1.mkv` 在 Android / Linux 上
/// 不是 host 路径，`p.basename` 会把整行当成文件名，导入后列表标题变成一整条
/// 路径。这里两个分隔符都认，取最后一段（与平台无关）。
String _playlistEntryName(String path) {
  final int slash = path.lastIndexOf('/');
  final int backslash = path.lastIndexOf(r'\');
  final int index = slash > backslash ? slash : backslash;
  if (index < 0 || index + 1 >= path.length) return path;
  return path.substring(index + 1);
}
