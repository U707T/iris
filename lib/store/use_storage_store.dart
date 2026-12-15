import 'package:collection/collection.dart';
import 'package:flutter_zustand/flutter_zustand.dart';
import 'package:iris/models/storages/storage.dart';
import 'package:iris/models/store/storage_state.dart';
import 'package:iris/store/persistence/json_persistence.dart';
import 'package:iris/store/persistence/key_value_store.dart';
import 'package:iris/store/persistent_store.dart';
import 'package:iris/store/state_decoders.dart';

class StorageStore extends PersistentStore<StorageState> {
  StorageStore({JsonPersistence<StorageState>? persistence})
    : super(
        StorageState(),
        persistence ??
            JsonPersistence<StorageState>(
              // WebDAV 凭据必须继续留在加密存储里。
              store: SecureKeyValueStore.instance,
              key: 'storage_state',
              fromJson: decodeStorageState,
              toJson: (state) => state.toJson(),
            ),
      );

  /// 存储配置复用父类的「先归档坏档再重置」实现。
  @override
  Future<List<String>> resetFailedState() => super.resetFailedState();

  Storage? findById(String id) =>
      state.storages.firstWhereOrNull((storage) => storage.id == id);

  Future<void> addStorage(Storage storage) async {
    if (!isLoaded) await ready;
    set(state.copyWith(storages: [...state.storages, storage]));
    await save(state);
  }

  Future<void> updateStorage(int index, Storage storage) async {
    if (!isLoaded) await ready;
    if (index < 0 || index >= state.storages.length) {
      return;
    }

    final previous = state.storages[index];
    set(
      state.copyWith(
        storages: [...state.storages]..[index] = storage,
        currentStorage: state.currentStorage?.id == previous.id
            ? storage
            : state.currentStorage,
        currentPath: state.currentStorage?.id == previous.id
            ? storage.basePath
            : state.currentPath,
      ),
    );
    await save(state);
  }

  Future<void> removeStorage(Storage storage) async {
    if (!isLoaded) await ready;
    // 按「实例」删：同一 id 有多条（历史数据里本地存储都叫 local）时，
    // 只删命中的那一条，并只清掉指向它的收藏，不能把同 id 的兄弟项一起清掉。
    final index = state.storages.indexOf(storage);
    final storages = [...state.storages];
    if (index >= 0) {
      storages.removeAt(index);
    } else {
      storages.removeWhere((s) => s.id == storage.id);
    }
    // 只有「删完之后没有同 id 存储了」才清理该 id 的收藏；
    // 否则留着兄弟存储的收藏（它们还指向仍然存在的存储）。
    final stillExists = storages.any((s) => s.id == storage.id);
    // 当前存储也按「实例」判断：历史数据里可能有多条 id='local' 的本地文件夹，
    // 浏览 B 时删除同 id 的 A 不能把 B 的 currentStorage/currentPath 清掉。
    // （Storage 是 Freezed 值类型，== 比较全部字段；index<0 的兜底分支会删掉
    // 所有同 id 条目，此时同 id 的当前存储也一定被删了。）
    final current = state.currentStorage;
    final removedCurrentStorage =
        current != null &&
        (current == storage || (index < 0 && current.id == storage.id));
    set(
      state.copyWith(
        storages: storages,
        favorites: stillExists
            ? state.favorites
            : state.favorites.where((f) => f.storageId != storage.id).toList(),
        currentStorage: removedCurrentStorage ? null : current,
        currentPath: removedCurrentStorage ? const [] : state.currentPath,
      ),
    );
    await save(state);
  }

  Future<void> addFavorite(Favorite favorite) async {
    if (!isLoaded) await ready;
    final exists = state.favorites.any(
      (item) =>
          item.storageId == favorite.storageId &&
          const ListEquality<String>().equals(item.path, favorite.path),
    );
    if (exists) return;
    set(state.copyWith(favorites: [...state.favorites, favorite]));
    await save(state);
  }

  Future<void> removeFavorite(Favorite favorite) async {
    if (!isLoaded) await ready;
    set(state.copyWith(favorites: [...state.favorites]..remove(favorite)));
    await save(state);
  }

  Future<void> updateCurrentStorage(Storage? storage) async {
    if (!isLoaded) await ready;
    set(state.copyWith(currentStorage: storage));
    await save(state);
  }

  Future<void> updateCurrentPath(List<String> path) async {
    if (!isLoaded) await ready;
    set(state.copyWith(currentPath: path));
    await save(state);
  }

  @override
  Future<StorageState?> load() => loadPersisted();
}

StorageStore useStorageStore() => create(() => StorageStore());
