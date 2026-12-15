import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:iris/l10n/app_localizations.dart';

/// 目录读取失败的原因分类。
///
/// 以前 `files.dart` 把所有 `isError` 都渲染成同一句「无法获取文件」：网络
/// 超时、无权限、连接配置失效看起来一模一样，也没有重试入口。这里只做分类，
/// 文案由 UI 层按本地化映射（与播放错误原因同一套做法）。
enum FileListErrorReason {
  /// 网络 / WebDAV 请求超时。
  timeout,

  /// 网络不可达 / 连接被拒绝。
  network,

  /// 无权限、路径不存在或磁盘不可读。
  unreadable,

  /// 网络存储的连接配置变了（地址 / 凭据 / 证书）。
  connectionChanged,

  /// 其它未归类错误。
  unknown,
}

/// 把目录读取抛出的错误映射成可读原因。
///
/// WebDAV 客户端在连接配置失效时抛 [StateError]（与播放错误里「连接配置
/// 变更」的判断口径一致）；底层连接失败则是 [SocketException] /
/// [HttpException]。
FileListErrorReason classifyFileListError(Object error) {
  if (error is TimeoutException) return FileListErrorReason.timeout;
  if (error is PlatformException) return FileListErrorReason.unreadable;
  if (error is SocketException || error is HttpException) {
    return FileListErrorReason.network;
  }
  if (error is FileSystemException) return FileListErrorReason.unreadable;
  if (error is StateError) return FileListErrorReason.connectionChanged;
  return FileListErrorReason.unknown;
}

/// 目录读取失败原因 → 一行本地化文案。
String fileListErrorLabel(AppLocalizations t, FileListErrorReason reason) {
  return switch (reason) {
    FileListErrorReason.timeout => t.files_error_timeout,
    FileListErrorReason.network => t.files_error_network,
    FileListErrorReason.unreadable => t.files_error_unreadable,
    FileListErrorReason.connectionChanged => t.files_error_connection_changed,
    FileListErrorReason.unknown => t.unable_to_fetch_files,
  };
}
