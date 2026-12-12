import 'package:flutter_test/flutter_test.dart';
import 'package:iris/l10n/app_localizations_en.dart';
import 'package:iris/l10n/app_localizations_zh.dart';
import 'package:iris/models/file.dart';
import 'package:iris/models/store/play_queue_state.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_play_queue_store.dart';
import 'package:iris/utils/queue_backup.dart';
import 'package:iris/utils/queue_import.dart';

/// 导入备份的两条用户可见约定:
/// - 备份里被丢掉的坏条目要报出来, 不能只报「已导入 N 条」;
/// - 「替换当前」与「从文件夹打开文件」同口径: 覆盖后关掉随机播放。
PlayQueueState _state(List<String> uris) => PlayQueueState(
  playQueue: [
    for (var i = 0; i < uris.length; i++)
      PlayQueueItem(
        file: FileItem(name: uris[i], uri: uris[i], type: ContentType.video),
        index: i,
      ),
  ],
  currentIndex: 0,
);

void main() {
  group('导入提示文案', () {
    test('没有坏条目时保持原文案', () {
      final en = AppLocalizationsEn();
      expect(backupImportedMessage(en, count: 3), en.backup_imported(3));
    });

    test('有坏条目时写出跳过多少条', () {
      final en = AppLocalizationsEn();
      final withDropped = backupImportedMessage(en, count: 3, dropped: 2);
      expect(withDropped, en.backup_imported_dropped(3, 2));
      expect(withDropped, contains('2'));

      final zh = AppLocalizationsZh();
      expect(backupImportedMessage(zh, count: 3, dropped: 2), contains('跳过'));
    });
  });

  group('把导入结果写进队列', () {
    tearDown(() async {
      await useAppStore().updateShuffle(false);
      await usePlayQueueStore().update(playQueue: const [], index: 0);
    });

    test('替换导入会关掉随机播放', () async {
      final queueStore = usePlayQueueStore();
      final appStore = useAppStore();

      await queueStore.update(
        playQueue: _state(['/old.mp4']).playQueue,
        index: 0,
      );
      await appStore.updateShuffle(true);

      await applyQueueImport(_state(['/a.mp4', '/b.mp4']), replace: true);

      expect(appStore.state.shuffle, isFalse, reason: '导入的是原始顺序，不该继续标着随机');
      expect(queueStore.state.playQueue.map((item) => item.file.uri), [
        '/a.mp4',
        '/b.mp4',
      ]);
      expect(queueStore.state.currentIndex, 0);
    });

    test('合并导入不动随机状态', () async {
      final queueStore = usePlayQueueStore();
      final appStore = useAppStore();

      await queueStore.update(
        playQueue: _state(['/old.mp4']).playQueue,
        index: 0,
      );
      await appStore.updateShuffle(true);

      final merged = mergePlayQueueImport(
        current: queueStore.state,
        imported: _state(['/a.mp4', '/b.mp4']),
      );
      await applyQueueImport(merged, replace: false);

      expect(appStore.state.shuffle, isTrue, reason: '合并只是追加，原有顺序还在');
      expect(queueStore.state.playQueue, hasLength(3));
    });
  });
}
