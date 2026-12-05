import 'package:flutter_test/flutter_test.dart';
import 'package:iris/models/file.dart';
import 'package:iris/store/use_play_queue_store.dart';

/// 停止态（`currentIndex = -1`，Ctrl+C 关闭当前媒体后队列保留）下「加入队列」
/// 必须有可见反馈：选中新条目并显示，而不是继续停在空播放页。
void main() {
  FileItem video(String name) =>
      FileItem(name: name, uri: name, type: ContentType.video);

  test('停止态加入队列后选中新增条目（不自动播放）', () async {
    final store = usePlayQueueStore();
    final existing = PlayQueueItem(file: video('old'), index: 0);
    await store.update(playQueue: [existing], index: -1);
    expect(store.state.currentIndex, -1);

    await store.add([video('new')]);

    expect(store.state.playQueue, hasLength(2));
    expect(store.state.currentIndex, 1);
    expect(
      store.state.playQueue.firstWhere((e) => e.index == 1).file.name,
      'new',
    );
  });

  test('空队列加入第一条时选中它', () async {
    final store = usePlayQueueStore();
    await store.update(playQueue: const [], index: 0);

    await store.add([video('first')]);
    expect(store.state.currentIndex, 0);
    expect(store.state.playQueue, hasLength(1));
  });

  test('已有选中条目时加入队列不改变当前播放项', () async {
    final store = usePlayQueueStore();
    await store.update(
      playQueue: [
        PlayQueueItem(file: video('a'), index: 0),
        PlayQueueItem(file: video('b'), index: 1),
      ],
      index: 1,
    );

    await store.add([video('c')]);
    expect(store.state.currentIndex, 1);
    expect(store.state.playQueue, hasLength(3));
  });
}
