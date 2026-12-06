import 'package:flutter_test/flutter_test.dart';
import 'package:iris/models/storages/storage.dart';
import 'package:iris/models/store/storage_state.dart';
import 'package:iris/store/use_storage_store.dart';

/// 本地存储 id 唯一化：删一条不能连带删掉别的本地存储与它们的收藏。
///
/// 以前所有本地文件夹都用 `id = 'local'`，而 `removeStorage` 按 id 过滤，
/// 删一个本地存储会把同 id 的兄弟项一起删掉，连带清空它们的收藏。
void main() {
  test('newLocalStorageId 每次都不一样', () {
    final ids = List.generate(50, (_) => newLocalStorageId()).toSet();
    expect(ids.length, 50);
    for (final id in ids) {
      expect(id, isNot(localStorageId));
      expect(id.startsWith('local-'), isTrue);
    }
  });

  test('删一个本地存储不影响同 id 历史数据里的其它项', () async {
    // 直接构造 store（不走磁盘），模拟旧数据：两条都叫 local
    final store = StorageStore();
    final a = LocalStorage(
      id: localStorageId,
      type: StorageType.internal,
      name: 'A',
      basePath: ['/storage/emulated/0'],
    );
    final b = LocalStorage(
      id: localStorageId,
      type: StorageType.sdcard,
      name: 'B',
      basePath: ['/sdcard'],
    );
    final favA = Favorite(storageId: localStorageId, path: ['a']);
    final favB = Favorite(storageId: localStorageId, path: ['b']);

    store.set(
      StorageState(
        storages: [a, b],
        favorites: [favA, favB],
        currentStorage: a,
        currentPath: const ['a'],
      ),
    );

    // 按实例删 a：b 与它的收藏都要留着
    await store.removeStorage(a);

    expect(store.state.storages.length, 1);
    expect(store.state.storages.first.name, 'B');
    expect(store.state.favorites.length, 2, reason: '同 id 的兄弟项还在，收藏不能清');
    expect(store.state.currentStorage, isNull);
  });

  test('浏览同 id 的 B 时删除 A，不清空 B 的 currentStorage/currentPath', () async {
    final store = StorageStore();
    final a = LocalStorage(
      id: localStorageId,
      type: StorageType.internal,
      name: 'A',
      basePath: ['/storage/emulated/0'],
    );
    final b = LocalStorage(
      id: localStorageId,
      type: StorageType.sdcard,
      name: 'B',
      basePath: ['/sdcard'],
    );

    store.set(
      StorageState(
        storages: [a, b],
        currentStorage: b,
        currentPath: const ['movies'],
      ),
    );

    await store.removeStorage(a);

    expect(store.state.storages.map((s) => s.name), ['B']);
    expect(store.state.currentStorage?.name, 'B', reason: '删 A 不能把 B 的当前存储清空');
    expect(store.state.currentPath, ['movies']);
  });
}
