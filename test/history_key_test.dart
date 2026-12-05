import 'package:flutter_test/flutter_test.dart';
import 'package:iris/models/file.dart';
import 'package:iris/models/progress.dart';
import 'package:iris/models/store/history_state.dart';
import 'package:iris/models/storages/storage.dart';
import 'package:iris/utils/history_migration.dart';

/// 历史键规范化：同一个文件经应用内浏览 / 拖放 / 外部打开必须共享续播点。
///
/// 旧键是 `'$storageId:$uri'`，而用户自己添加的文件夹有唯一 id
/// （local-<时间戳>-<序号>），拖放 / 外部打开用 `local`：同一个文件被拆成
/// 两条历史，续播点丢失。这里锁住规范化结果与读取时迁移合并。
FileItem _video(String uri, {String storageId = localStorageId}) {
  final segments = uri.split(RegExp(r'[\\/]'));
  return FileItem(
    storageId: storageId,
    name: segments.isEmpty ? uri : segments.last,
    uri: uri,
    type: ContentType.video,
  );
}

Progress _progress(
  FileItem file, {
  required DateTime dateTime,
  int minutes = 0,
}) {
  return Progress(
    dateTime: dateTime,
    position: Duration(minutes: minutes),
    duration: const Duration(hours: 1),
    file: file,
  );
}

void main() {
  group('FileItem.getID 规范化', () {
    test('不同 storageId 的同一本地文件得到同一个键', () {
      expect(
        _video(r'D:\Movies\A.mkv', storageId: 'local').getID(),
        _video(r'D:\Movies\A.mkv', storageId: 'local-1759000000000-0').getID(),
      );
    });

    test('Windows 大小写与分隔符变体得到同一个键', () {
      expect(
        _video(r'D:\Movies\A.mkv').getID(),
        _video('d:/movies/a.mkv').getID(),
      );
    });

    test('UNC 网络路径大小写变体得到同一个键', () {
      expect(
        _video(r'\\NAS\Media\A.mkv').getID(),
        _video(r'\\nas\media\a.mkv').getID(),
      );
    });

    test('不同文件仍然是不同的键', () {
      expect(
        _video(r'D:\Movies\A.mkv').getID(),
        isNot(_video(r'D:\Movies\B.mkv').getID()),
      );
    });

    test('非 Windows 本地路径大小写敏感，只归一化', () {
      expect(
        _video('/storage/emulated/0/Movies/A.mkv').getID(),
        _video(
          '/storage/emulated/0/Movies/A.mkv',
          storageId: 'local-1',
        ).getID(),
      );
      expect(
        _video('/storage/emulated/0/Movies/A.mkv').getID(),
        isNot(_video('/storage/emulated/0/Movies/a.mkv').getID()),
      );
    });

    test('WebDAV 忽略 query / fragment / 默认端口，host 大小写不敏感', () {
      expect(
        _video('https://Host:443/a/b.mkv?token=1#t=3').getID(),
        _video('https://host/a/b.mkv').getID(),
      );
    });

    test('content:// 保持旧键（会话级来源不落历史）', () {
      final file = FileItem(
        storageId: 'local',
        name: 'a.mp4',
        uri: 'content://media/external/video/1',
        type: ContentType.video,
      );
      expect(file.getID(), 'local:content://media/external/video/1');
    });
  });

  group('读取时迁移历史键', () {
    test('同一文件的旧键 / 新键合并，保留 dateTime 较新的一条', () {
      final olderFile = _video(r'D:\Movies\A.mkv', storageId: 'local');
      final newerFile = _video(
        r'D:\Movies\A.mkv',
        storageId: 'local-1759000000000-0',
      );
      final older = _progress(
        olderFile,
        dateTime: DateTime.utc(2026, 1, 1),
        minutes: 10,
      );
      final newer = _progress(
        newerFile,
        dateTime: DateTime.utc(2026, 1, 2),
        minutes: 40,
      );
      final state = HistoryState(
        history: {
          'local:D:\\Movies\\A.mkv': older,
          'local-1759000000000-0:D:\\Movies\\A.mkv': newer,
        },
      );

      final migrated = migrateHistoryKeys(state);

      expect(migrated.history, hasLength(1));
      expect(migrated.history.keys.single, newer.file.getID());
      expect(
        migrated.history.values.single.position,
        const Duration(minutes: 40),
      );
    });

    test('不同文件的历史条目都保留', () {
      final a = _progress(
        _video(r'D:\Movies\A.mkv'),
        dateTime: DateTime.utc(2026, 1, 1),
      );
      final b = _progress(
        _video(r'D:\Movies\B.mkv'),
        dateTime: DateTime.utc(2026, 1, 2),
      );
      final migrated = migrateHistoryKeys(
        HistoryState(history: {'old-a': a, 'old-b': b}),
      );

      expect(migrated.history, hasLength(2));
      expect(migrated.history.containsKey(a.file.getID()), isTrue);
      expect(migrated.history.containsKey(b.file.getID()), isTrue);
    });

    test('已经规范化时不重建状态对象', () {
      final file = _video(r'D:\Movies\A.mkv');
      final progress = _progress(file, dateTime: DateTime.utc(2026, 1, 1));
      final state = HistoryState(history: {file.getID(): progress});

      expect(identical(migrateHistoryKeys(state), state), isTrue);
    });
  });
}
