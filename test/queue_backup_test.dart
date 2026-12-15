import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:iris/models/file.dart';
import 'package:iris/models/progress.dart';
import 'package:iris/models/store/history_state.dart';
import 'package:iris/models/store/play_queue_state.dart';
import 'package:iris/utils/queue_backup.dart';

/// 队列 / 历史备份格式：
/// - JSON 备份导出后必须能原样回灌（含 currentIndex 与播放位置）；
/// - 坏条目只丢自己，并统计丢弃数量（不静默改小备份）；
/// - M3U8 导出跳过会话级 SAF 条目，导入只收能看出媒体类型的行；
/// - 「合并到末尾」必须重新编号，不能和现有条目的 index 撞车。
PlayQueueItem _item(
  int index,
  String uri, {
  ContentType type = ContentType.video,
  String? name,
}) => PlayQueueItem(
  file: FileItem(name: name ?? 'f$index.mkv', uri: uri, type: type),
  index: index,
);

PlayQueueState _state(List<PlayQueueItem> items, int currentIndex) =>
    PlayQueueState(playQueue: items, currentIndex: currentIndex);

void main() {
  group('队列 JSON 备份', () {
    test('导出后可以原样回灌', () {
      final state = _state([
        _item(0, r'D:\v\a.mkv'),
        _item(3, 'https://ex.com/b.mp4'),
      ], 3);

      final encoded = encodePlayQueueBackup(
        state,
        exportedAt: DateTime.utc(2026, 12, 6, 8),
      );
      expect(encoded, contains('"format": "iris.play-queue"'));
      expect(encoded, contains('2026-12-06T08:00:00.000Z'));

      final decoded = decodeBackupContent(encoded);
      expect(decoded, isA<PlayQueueBackup>());
      final backup = decoded as PlayQueueBackup;
      expect(backup.state.playQueue.map((item) => item.file.uri), [
        r'D:\v\a.mkv',
        'https://ex.com/b.mp4',
      ]);
      expect(backup.state.currentIndex, 3);
      expect(backup.droppedEntries, 0);
    });

    test('坏条目只丢自己，并统计丢弃数量', () {
      final content = jsonEncode({
        'format': playQueueBackupFormat,
        'version': backupFormatVersion,
        'data': {
          'playQueue': [
            {
              'file': {'name': 'a.mkv', 'uri': 'D:/v/a.mkv', 'type': 'video'},
              'index': 0,
            },
            // 缺 file：整条无效，但不能连坐整份备份
            {'index': 1},
          ],
          'currentIndex': 0,
        },
      });

      final backup = decodeBackupContent(content) as PlayQueueBackup;
      expect(backup.state.playQueue, hasLength(1));
      expect(backup.droppedEntries, 1);
    });

    test('兼容没有 format 包裹的裸状态', () {
      final backup = decodeBackupContent(
        jsonEncode({'playQueue': [], 'currentIndex': 0}),
      ) as PlayQueueBackup;
      expect(backup.state.playQueue, isEmpty);
    });

    test('兼容当前 JsonPersistence 的 schema/data 落盘文件', () {
      final state = _state([_item(0, '/v/a.mp4')], 0);
      final content = jsonEncode({'schema': 1, 'data': state.toJson()});
      final backup = decodeBackupContent(content) as PlayQueueBackup;
      expect(backup.state.playQueue.single.file.uri, '/v/a.mp4');
      expect(backup.state.currentIndex, 0);
    });

    test('无法识别的内容抛 FormatException', () {
      expect(() => decodeBackupContent(''), throwsFormatException);
      expect(() => decodeBackupContent('not a backup'), throwsFormatException);
      expect(
        () => decodeBackupContent(jsonEncode({'foo': 1})),
        throwsFormatException,
      );
      expect(
        () => decodeBackupContent(
          jsonEncode({'format': 'other.tool', 'data': {}}),
        ),
        throwsFormatException,
      );
    });
  });

  group('历史 JSON 备份', () {
    test('导出后可以原样回灌（保留续播点）', () {
      final state = HistoryState(
        history: {
          'file:d:/v/a.mkv': Progress(
            dateTime: DateTime.utc(2026, 12, 1),
            position: const Duration(minutes: 3),
            duration: const Duration(minutes: 90),
            file: FileItem(
              name: 'a.mkv',
              uri: r'D:\v\a.mkv',
              type: ContentType.video,
            ),
          ),
        },
      );

      final decoded = decodeBackupContent(
        encodePlayHistoryBackup(state),
      ) as PlayHistoryBackup;
      expect(decoded.state.history, hasLength(1));
      expect(
        decoded.state.history.values.single.position,
        const Duration(minutes: 3),
      );
      expect(decoded.droppedEntries, 0);
    });
  });

  group('M3U8', () {
    test('导出 #EXTM3U 头 + 文件 URI，跳过 SAF 会话条目', () {
      final state = _state([
        _item(0, r'D:\v\a.mkv'),
        _item(1, 'content://media/2'),
        _item(2, 'https://ex.com/c.mp4'),
      ], 0);

      final lines = encodePlayQueueM3u8(state).trim().split('\n');
      expect(lines, ['#EXTM3U', r'D:\v\a.mkv', 'https://ex.com/c.mp4']);
      expect(m3u8EntryCount(state), 2);
    });

    test('导入 m3u 只收媒体行，跳过注释与网页', () {
      final content = [
        '#EXTM3U',
        '#EXTINF:-1,第一集',
        r'D:\v\ep1.mkv',
        'https://example.com/watch',
        '',
        '/v/ep2.mp3',
      ].join('\n');

      final backup = decodeBackupContent(content) as PlaylistBackup;
      expect(backup.files.map((file) => file.name), ['ep1.mkv', 'ep2.mp3']);
      expect(backup.files.map((file) => file.type), [
        ContentType.video,
        ContentType.audio,
      ]);
    });

    test('空播放列表无法识别', () {
      expect(() => decodeBackupContent('#EXTM3U\n'), throwsFormatException);
    });
  });

  group('合并导入', () {
    test('接在末尾并重新编号，保留当前选中项', () {
      final current = _state([_item(0, '/a.mp4'), _item(2, '/b.mp4')], 2);
      final imported = _state([_item(0, '/c.mp4'), _item(1, '/d.mp4')], 0);

      final merged = mergePlayQueueImport(current: current, imported: imported);

      expect(merged.playQueue.map((item) => item.file.uri), [
        '/a.mp4',
        '/b.mp4',
        '/c.mp4',
        '/d.mp4',
      ]);
      expect(merged.playQueue.map((item) => item.index), [0, 2, 3, 4]);
      expect(merged.currentIndex, 2);
    });

    test('当前队列为空：直接使用备份', () {
      final imported = _state([_item(0, '/c.mp4')], 0);
      final merged = mergePlayQueueImport(
        current: const PlayQueueState(),
        imported: imported,
      );
      expect(identical(merged, imported), isTrue);
    });

    test('当前处于停止态（-1）：选中导入的第一条', () {
      final current = _state([_item(0, '/a.mp4')], -1);
      final imported = _state([_item(0, '/c.mp4')], 0);

      final merged = mergePlayQueueImport(current: current, imported: imported);
      expect(merged.currentIndex, 1, reason: '导入后界面不能停在空态');
    });
  });
}
