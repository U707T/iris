import 'package:flutter_test/flutter_test.dart';
import 'package:iris/models/file.dart';
import 'package:iris/models/store/play_queue_state.dart';
import 'package:iris/store/persistence/json_persistence.dart';
import 'package:iris/store/persistence/key_value_store.dart';
import 'package:iris/store/state_decoders.dart';
import 'package:iris/store/use_play_queue_store.dart';

/// 删除队列条目时的落盘判定。
///
/// 场景来源：原队列 A（本地）→ 打开全 SAF 的临时队列 B/C（不落盘，保留 A 的
/// 快照）→ 删掉 B。旧实现删除路径一律 `keepPreviousWhenEmpty: false`，把 A 的
/// 快照写成空队列，重启后原队列凭空消失。
///
/// 修复后的规则：只有删掉的是**可恢复**（非 content://）条目时才清快照；
/// 删的只是会话级 SAF 条目时保留上一份真正的队列快照。
class _MemoryStore implements KeyValueStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

const String _key = 'playQueue_state';

JsonPersistence<PlayQueueState> _persistence(KeyValueStore store) =>
    JsonPersistence<PlayQueueState>(
      store: store,
      key: _key,
      fromJson: decodePlayQueueState,
      toJson: (state) => state.toJson(),
    );

FileItem _local(String name) =>
    FileItem(name: name, uri: '/videos/$name', type: ContentType.video);

FileItem _saf(String name) => FileItem(
  name: '$name.saf',
  uri: 'content://media/$name',
  type: ContentType.video,
);

PlayQueueItem _item(FileItem file, int index) =>
    PlayQueueItem(file: file, index: index);

/// 新建一个 store = 一次"重启": 从同一份持久化里重新读盘。
Future<PlayQueueStore> _restart(KeyValueStore store) async {
  final restarted = PlayQueueStore(persistence: _persistence(store));
  await restarted.ready;
  return restarted;
}

void main() {
  test('全 SAF 队列删一项: 重启仍保留打开 SAF 之前的那份队列', () async {
    final store = _MemoryStore();
    final before = await _restart(store);
    final a = _local('a.mp4');
    final b = _local('b.mp4');
    await before.update(playQueue: [_item(a, 0), _item(b, 1)], index: 0);

    // 打开 SAF 视频: 临时队列全是 content://, 不落盘 (保留 a/b 的快照)
    final safB = _saf('b');
    final safC = _saf('c');
    await before.update(playQueue: [_item(safB, 0), _item(safC, 1)], index: 0);
    // 删掉其中一条 SAF 条目: 这份临时队列本来就没落盘, 删除不能把原队列写成空
    await before.remove(_item(safB, 0));

    final after = await _restart(store);
    expect(after.state.playQueue.map((item) => item.file.name).toList(), [
      'a.mp4',
      'b.mp4',
    ], reason: '删 SAF 条目不能清掉打开 SAF 之前那份队列的快照');
    expect(after.state.currentIndex, 0);

    await before.dispose();
    await after.dispose();
  });

  test('全 SAF 队列删到空: 也不清空原快照', () async {
    final store = _MemoryStore();
    final before = await _restart(store);
    final a = _local('a.mp4');
    await before.update(playQueue: [_item(a, 0)], index: 0);

    final saf = _saf('only');
    await before.update(playQueue: [_item(saf, 0)], index: 0);
    await before.remove(_item(saf, 0));
    expect(before.state.playQueue, isEmpty);

    final after = await _restart(store);
    expect(after.state.playQueue.map((item) => item.file.name).toList(), [
      'a.mp4',
    ]);

    await before.dispose();
    await after.dispose();
  });

  test('混合队列删掉最后一个本地项: 重启不复活该条目', () async {
    final store = _MemoryStore();
    final before = await _restart(store);
    final a = _local('a.mp4');
    final safB = _saf('b');
    await before.update(playQueue: [_item(a, 0)], index: 0);
    await before.update(playQueue: [_item(a, 0), _item(safB, 1)], index: 1);
    // 删掉唯一的可恢复项: 剩下的 SAF 条目不能落盘, 这里必须写空快照
    await before.remove(_item(a, 0));

    final after = await _restart(store);
    expect(after.state.playQueue, isEmpty, reason: '已删掉的本地条目不能在重启后复活');

    await before.dispose();
    await after.dispose();
  });

  test('删 SAF 条目但还剩本地项: 照常写回剩下的队列', () async {
    final store = _MemoryStore();
    final before = await _restart(store);
    final a = _local('a.mp4');
    final safB = _saf('b');
    await before.update(playQueue: [_item(a, 0)], index: 0);
    await before.update(playQueue: [_item(a, 0), _item(safB, 1)], index: 0);
    await before.remove(_item(safB, 1));

    final after = await _restart(store);
    expect(after.state.playQueue.map((item) => item.file.name).toList(), [
      'a.mp4',
    ]);
    expect(after.state.currentIndex, 0);

    await before.dispose();
    await after.dispose();
  });
}
