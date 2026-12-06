import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris/hooks/ui/use_persistence_health.dart';
import 'package:iris/models/store/app_state.dart';
import 'package:iris/models/store/history_state.dart';
import 'package:iris/models/store/play_queue_state.dart';
import 'package:iris/models/store/storage_state.dart';
import 'package:iris/store/persistence/json_persistence.dart';
import 'package:iris/store/persistence/key_value_store.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_history_store.dart';
import 'package:iris/store/use_play_queue_store.dart';
import 'package:iris/store/use_storage_store.dart';
// ignore: depend_on_referenced_packages
import 'package:zustand/zustand.dart';

class _MemoryStore implements KeyValueStore {
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
  @override
  Future<void> delete(String key) async {}
}

JsonPersistence<T> _persistence<T>(T Function(Map<String, dynamic>) fromJson) =>
    JsonPersistence<T>(
      store: _MemoryStore(),
      key: '$T',
      fromJson: fromJson,
      toJson: (_) => {},
    );

void main() {
  late JsonPersistence<AppState> appPersistence;
  late JsonPersistence<PlayQueueState> queuePersistence;
  late JsonPersistence<HistoryState> historyPersistence;
  late JsonPersistence<StorageState> storagePersistence;

  // Store 的异步初始化与清理放在 widget 测试的虚拟时钟之外。
  setUp(() async {
    appPersistence = _persistence(AppState.fromJson);
    queuePersistence = _persistence(PlayQueueState.fromJson);
    historyPersistence = _persistence(HistoryState.fromJson);
    storagePersistence = _persistence(StorageState.fromJson);
    final app = AppStore(persistence: appPersistence);
    final queue = PlayQueueStore(persistence: queuePersistence);
    final history = HistoryStore(persistence: historyPersistence);
    final storage = StorageStore(persistence: storagePersistence);
    final locator = StoreLocator();
    locator.put(AppStore, app);
    locator.put(PlayQueueStore, queue);
    locator.put(HistoryStore, history);
    locator.put(StorageStore, storage);
    await Future.wait([app.ready, queue.ready, history.ready, storage.ready]);
  });

  tearDown(() async {
    final locator = StoreLocator();
    // create() 同时注册 factory 和实例，逐个删除避免重复清理同一个 store。
    await locator.delete(AppStore);
    await locator.delete(PlayQueueStore);
    await locator.delete(HistoryStore);
    await locator.delete(StorageStore);
    await locator.dispose();
  });

  testWidgets(
    'health polling rebuilds only for changed failures and cancels on unmount',
    (tester) async {
      var builds = 0;
      late PersistenceHealth health;
      await tester.pumpWidget(
        HookBuilder(
          builder: (_) {
            builds++;
            health = usePersistenceHealth();
            return const SizedBox.shrink();
          },
        ),
      );
      expect(builds, 1);
      expect(health.hasFailure, isFalse);

      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(builds, 1, reason: '健康状态未变时不得每半秒重建整个应用');

      const diskError = FileSystemException('disk full');
      queuePersistence.lastSaveError = diskError;
      await tester.pump(const Duration(milliseconds: 500));
      expect(builds, 2);
      expect(health.failedStores.single.kind, PersistenceStoreKind.playQueue);
      expect(health.failedStores.single.error, same(diskError));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(builds, 2, reason: '同一错误持续存在时也不得重建');

      const changedError = FileSystemException('permission denied');
      queuePersistence.lastSaveError = changedError;
      await tester.pump(const Duration(milliseconds: 500));
      expect(builds, 3);
      expect(health.failedStores.single.error, same(changedError));

      // 错误总数相同时，也必须识别来源变化。
      queuePersistence.lastSaveError = null;
      storagePersistence.lastSaveError = diskError;
      await tester.pump(const Duration(milliseconds: 500));
      expect(builds, 4);
      expect(health.failedStores.single.kind, PersistenceStoreKind.storage);
      appPersistence.lastSaveError = diskError;
      historyPersistence.lastSaveError = diskError;
      await tester.pump(const Duration(milliseconds: 500));
      expect(builds, 5);
      expect(health.failedStores.map((failure) => failure.kind), [
        PersistenceStoreKind.settings,
        PersistenceStoreKind.history,
        PersistenceStoreKind.storage,
      ]);

      storagePersistence.lastSaveError = null;
      appPersistence.lastSaveError = null;
      historyPersistence.lastSaveError = null;
      await tester.pump(const Duration(milliseconds: 500));
      expect(builds, 6);
      expect(health.hasFailure, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
      expect(builds, 6);
      expect(tester.takeException(), isNull);
    },
  );
}
