import 'dart:async';
import 'dart:io';

import 'package:iris/l10n/app_localizations.dart';

/// 播放失败的粗分类。
///
/// 之前所有错误 (装载超时 / 文件不存在 / WebDAV 连接被改 / 解码器报错) 都只显示
/// 「播放失败」, 用户无法区分「文件坏了」「网络断了」「凭据/连接配置变了」。
/// 这里只做**展示与重试策略**需要的粗分类, 不尝试替代底层错误。
enum PlaybackErrorReason {
  timeout,
  connectionChanged,
  notFound,
  certificate,
  network,
  decode,
  unknown,
}

/// 网络源 (http / https) 才做更长的 open 超时和有限自动重试。
///
/// 本地文件重试没有意义 (坏档不会自己变好); 休眠的网络盘 / 慢速 WebDAV
/// 则经常在重连或重试后成功。
bool isNetworkPlaybackSource(String uri) {
  final scheme = Uri.tryParse(uri)?.scheme.toLowerCase();
  return scheme == 'http' || scheme == 'https';
}

/// 把错误对象/文本映射成 [PlaybackErrorReason]。
///
/// 顺序有意义: 先看具体类型, 再用文本兜底。media_kit 的错误流只给字符串
/// (例如 `Failed to open ...`), 所以文本匹配必须尽量宽松但避免误判。
PlaybackErrorReason classifyPlaybackError(Object? error) {
  if (error == null) return PlaybackErrorReason.unknown;

  if (error is TimeoutException) return PlaybackErrorReason.timeout;
  // WebDAV 连接被编辑后, 旧队列条目的地址不再属于当前 origin (见
  // webdav.dart:getWebDAVAuthForUri): 这是配置问题, 重试不会好。
  // 其它 StateError (播放器已释放等) 不一定是配置问题, 不在这里断言。
  if (error is StateError) {
    final message = error.message.toString().toLowerCase();
    if (message.contains('webdav') ||
        message.contains('connection') ||
        message.contains('origin') ||
        message.contains('belong')) {
      return PlaybackErrorReason.connectionChanged;
    }
    return PlaybackErrorReason.unknown;
  }
  if (error is FileSystemException) return PlaybackErrorReason.notFound;

  final message = error.toString().toLowerCase();

  if (message.contains('certificate') ||
      message.contains('cert verify') ||
      message.contains('tls') ||
      message.contains('ssl handshake')) {
    return PlaybackErrorReason.certificate;
  }
  if (message.contains('timed out') ||
      message.contains('timeout') ||
      message.contains('deadline exceeded')) {
    return PlaybackErrorReason.timeout;
  }
  if (message.contains('no such file') ||
      message.contains('does not exist') ||
      message.contains('not found') ||
      message.contains('no such directory')) {
    return PlaybackErrorReason.notFound;
  }
  if (message.contains('decode') ||
      message.contains('codec') ||
      message.contains('unsupported format')) {
    return PlaybackErrorReason.decode;
  }
  if (message.contains('unauthorized') ||
      message.contains('forbidden') ||
      message.contains(' 401') ||
      message.contains(' 403')) {
    return PlaybackErrorReason.connectionChanged;
  }
  if (message.contains('connect') ||
      message.contains('connection') ||
      message.contains('network') ||
      message.contains('unreachable') ||
      message.contains('socket') ||
      message.contains('host')) {
    return PlaybackErrorReason.network;
  }

  return PlaybackErrorReason.unknown;
}

/// 错误卡片里显示的一行短原因。
String playbackErrorReasonText(
  AppLocalizations t,
  PlaybackErrorReason reason,
) => switch (reason) {
  PlaybackErrorReason.timeout => t.playback_error_timeout,
  PlaybackErrorReason.connectionChanged => t.playback_error_connection_changed,
  PlaybackErrorReason.notFound => t.playback_error_file_missing,
  PlaybackErrorReason.certificate => t.playback_error_certificate,
  PlaybackErrorReason.network => t.playback_error_network,
  PlaybackErrorReason.decode => t.playback_error_decode,
  PlaybackErrorReason.unknown => t.playback_error_unknown,
};
