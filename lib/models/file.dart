import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:flutter/foundation.dart';
import 'package:iris/models/storages/storage.dart';
import 'package:path/path.dart' as p;

part 'file.freezed.dart';
part 'file.g.dart';

enum ContentType { video, audio, image, other }

enum FileOptions { addToPlayQueue, remove, openInFolder }

@freezed
abstract class FileItem with _$FileItem {
  const FileItem._();
  const factory FileItem({
    @Default('') String storageId,
    @Default(StorageType.none) StorageType storageType,
    required String name,
    required String uri,
    @Default([]) List<String> path,
    @Default(false) bool isDir,
    @Default(0) int size,
    DateTime? lastModified,

    /// 媒体类型。**必须显式传**：以前默认 `video`，于是"系统选择器 / Intent
    /// 打开的音频"被当成视频（黑屏、没有封面，还会被算进短视频与画中画）。
    ///
    /// JSON 侧仍保留 `video` 作为缺省值：老版本存下来的队列里可能没有这个
    /// 字段，按视频处理与当时的显示行为一致。
    @JsonKey(defaultValue: ContentType.video) required ContentType type,
  }) = _FileItem;

  factory FileItem.fromJson(Map<String, dynamic> json) =>
      _$FileItemFromJson(json);

  /// 播放历史 / 续播用的稳定标识。
  ///
  /// 以前是 `'$storageId:$uri'`：同一个文件经「应用内浏览」（用户添加的文件夹
  /// 有唯一 id `local-<时间戳>-<序号>`）与「拖放 / 外部打开 / 命令行」
  /// （`storageId` 是 `local`）打开会得到两个键，续播点和历史被静默拆成多条。
  /// 现在按"归一化后的文件标识"计算，`storageId` 不再参与本地 / 网络文件：
  ///
  /// - Windows 盘符 / UNC 路径：合并 `/` 与 `\`、折叠大小写；
  /// - 其它本地路径（Android 等，大小写敏感）：只做路径归一化；
  /// - WebDAV / HTTP：`scheme://host:port` + path（不含 query / fragment）；
  /// - content:// 等会话级来源保持旧键（它们本来就不落历史）。
  String getID() {
    // Windows 路径必须在 Uri 解析之前判断: `D:\a.mkv` 会被解析成 scheme=d。
    if (_windowsPathPattern.hasMatch(uri)) {
      return 'file:${p.windows.normalize(uri).toLowerCase()}';
    }

    final Uri? parsed = Uri.tryParse(uri);
    final String scheme = parsed?.scheme.toLowerCase() ?? '';

    if (scheme == 'http' || scheme == 'https') {
      final String host = parsed!.host.toLowerCase();
      final int port = parsed.hasPort
          ? parsed.port
          : (scheme == 'https' ? 443 : 80);
      final String path = parsed.path.isEmpty
          ? '/'
          : p.posix.normalize(parsed.path);
      return '$scheme://$host:$port$path';
    }

    if (scheme.isNotEmpty) {
      // content:// / file:// 等: 没有跨入口的稳定语义, 保持旧键。
      return '$storageId:$uri';
    }

    return 'file:${p.posix.normalize(uri)}';
  }
}

final RegExp _windowsPathPattern = RegExp(r'^(?:[a-zA-Z]:[\\/]|\\\\)');

@freezed
abstract class PlayQueueItem with _$PlayQueueItem {
  const factory PlayQueueItem({required FileItem file, required int index}) =
      _PlayQueueItem;

  factory PlayQueueItem.fromJson(Map<String, dynamic> json) =>
      _$PlayQueueItemFromJson(json);
}
