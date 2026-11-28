import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:flutter/foundation.dart';
import 'package:iris/models/storages/storage.dart';

part 'file.freezed.dart';
part 'file.g.dart';

enum ContentType {
  video,
  audio,
  image,
  other,
}

enum FileOptions {
  addToPlayQueue,
  remove,
  openInFolder,
}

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

  String getID() => '$storageId:$uri';
}

@freezed
abstract class PlayQueueItem with _$PlayQueueItem {
  const factory PlayQueueItem({
    required FileItem file,
    required int index,
  }) = _PlayQueueItem;

  factory PlayQueueItem.fromJson(Map<String, dynamic> json) =>
      _$PlayQueueItemFromJson(json);
}
