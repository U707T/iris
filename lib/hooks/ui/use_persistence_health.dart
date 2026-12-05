import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:iris/store/persistent_store.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_history_store.dart';
import 'package:iris/store/use_play_queue_store.dart';
import 'package:iris/store/use_storage_store.dart';

/// 收集四个持久化 store 的读写错误，供 UI 常驻提示与手动恢复入口消费。
///
/// 以前错误只写 logger：用户看到的是「历史/设置/队列变空」，点保存也没反应；
/// 实际文件仍在，但没有入口告诉用户「本次不会写入」或「重置前会保留坏档」。
class PersistenceHealth {
  const PersistenceHealth(this.failedStores);

  final List<PersistenceFailure> failedStores;

  bool get hasFailure => failedStores.isNotEmpty;

  bool _hasSameFailures(PersistenceHealth other) {
    if (failedStores.length != other.failedStores.length) return false;
    for (var i = 0; i < failedStores.length; i++) {
      final current = failedStores[i];
      final previous = other.failedStores[i];
      if (current.label != previous.label ||
          !identical(current.error, previous.error) ||
          current.canArchive != previous.canArchive) {
        return false;
      }
    }
    return true;
  }

  static PersistenceFailure? failureFor(
    String label,
    PersistentStore<dynamic> store,
  ) {
    if (store.loadError == null && store.saveError == null) return null;
    return PersistenceFailure(
      label: label,
      error: store.loadError ?? store.saveError!,
      canArchive: store.canArchiveFailedState,
      reset: () => store.resetFailedState(),
    );
  }

  static PersistenceHealth read() {
    final stores = <(String, PersistentStore<dynamic>)>[
      ('设置', useAppStore()),
      ('播放队列', usePlayQueueStore()),
      ('历史', useHistoryStore()),
      ('存储 / 收藏', useStorageStore()),
    ];
    return PersistenceHealth([
      for (final (label, store) in stores)
        ?failureFor(label, store),
    ]);
  }
}

class PersistenceFailure {
  const PersistenceFailure({
    required this.label,
    required this.error,
    required this.canArchive,
    required this.reset,
  });

  final String label;
  final Object error;
  final bool canArchive;
  final Future<List<String>> Function() reset;
}

/// 全局 UI 消费状态：Store 自身不是 Hook / ChangeNotifier，定期轻量读取错误引用，
/// 只要错误状态变化就刷新 Banner。区间 500ms，启动错误提示最多延后半秒。
PersistenceHealth usePersistenceHealth() {
  final health = useState(PersistenceHealth.read());
  useEffect(() {
    final timer = Stream.periodic(const Duration(milliseconds: 500)).listen((_) {
      final next = PersistenceHealth.read();
      // 不把轮询本身变成全局刷新；read() 每次会生成新的列表和 reset 闭包，
      // 只比较 Banner 实际消费的错误来源、错误引用与恢复能力。
      if (!next._hasSameFailures(health.value)) {
        health.value = next;
      }
    });
    return timer.cancel;
  }, const []);
  return health.value;
}
