import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iris/utils/playback_error_reason.dart';

/// 播放错误分型: 错误卡片要显示一行可读原因, 并且只有网络源才自动重试。
/// 这里锁住纯函数映射, 避免以后又退化成只显示「播放失败」。
void main() {
  group('classifyPlaybackError', () {
    test('null → unknown', () {
      expect(classifyPlaybackError(null), PlaybackErrorReason.unknown);
    });

    test('TimeoutException → timeout', () {
      expect(
        classifyPlaybackError(TimeoutException('timed out')),
        PlaybackErrorReason.timeout,
      );
    });

    test('StateError → connectionChanged (WebDAV 连接被改)', () {
      expect(
        classifyPlaybackError(
          StateError(
            'The media URL no longer belongs to this WebDAV connection',
          ),
        ),
        PlaybackErrorReason.connectionChanged,
      );
    });

    test('FileSystemException → notFound', () {
      expect(
        classifyPlaybackError(
          const FileSystemException('Cannot open file', 'D:\\a.mkv'),
        ),
        PlaybackErrorReason.notFound,
      );
    });

    test('证书 / TLS 文本 → certificate', () {
      expect(
        classifyPlaybackError('TLS certificate verification failed'),
        PlaybackErrorReason.certificate,
      );
    });

    test('超时文本 (media_kit 错误流) → timeout', () {
      expect(
        classifyPlaybackError('Cannot open https://host/a.mkv: timed out'),
        PlaybackErrorReason.timeout,
      );
    });

    test('连接文本 → network', () {
      expect(
        classifyPlaybackError('Failed to connect to host: connection refused'),
        PlaybackErrorReason.network,
      );
    });

    test('解码文本 → decode', () {
      expect(
        classifyPlaybackError('Could not decode video: unsupported codec'),
        PlaybackErrorReason.decode,
      );
    });

    test('其它文本兜底为 unknown', () {
      expect(
        classifyPlaybackError('something odd'),
        PlaybackErrorReason.unknown,
      );
    });
  });

  test('只有 http(s) 是网络源', () {
    expect(isNetworkPlaybackSource('https://example.com/a.mkv'), isTrue);
    expect(isNetworkPlaybackSource('http://example.com/a.mp3'), isTrue);
    expect(isNetworkPlaybackSource('D:\\Movies\\A.mkv'), isFalse);
    expect(isNetworkPlaybackSource('content://media/1'), isFalse);
    expect(isNetworkPlaybackSource(''), isFalse);
  });
}
