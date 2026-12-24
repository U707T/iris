import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris/hooks/player/playback_load_session.dart';
import 'package:iris/hooks/player/use_player_engine.dart';
import 'package:iris/hooks/player/use_player_progress.dart';
import 'package:iris/models/file.dart';
import 'package:iris/models/progress.dart';
import 'package:iris/models/store/history_state.dart';
import 'package:iris/store/persistence/json_persistence.dart';
import 'package:iris/store/persistence/key_value_store.dart';
import 'package:iris/store/use_history_store.dart';
import 'package:media_kit/media_kit.dart';
// ignore: depend_on_referenced_packages
import 'package:zustand/zustand.dart';

/// 「清错重试又跳回历史点」的回归。
///
/// 运行期错误（播放中的后端 error 流）会让 `isReady` 短暂变 false，但媒体、
/// 位置与装载代际都还在。旧实现把"是否就绪"当成恢复去重键，错误一来就清标记，
/// 用户点「重试」（只清错误、不重新 open）后又从历史位置 seek 一次 —— 播放中
/// 的视频突然跳回上次退出点。
///
/// 修复后按「成功装载代次」去重：只有真正重新 open（新代际）才允许再恢复。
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

class _State extends Fake implements PlayerState {
  @override
  Duration duration = Duration.zero;

  @override
  Duration position = Duration.zero;
}

class _Player extends Fake implements Player {
  final backendState = _State();
  final trace = <String>[];
  String media = 'none';

  @override
  PlayerState get state => backendState;

  Future<void> openEntry(FileItem file) async {
    trace.add('open-start:${file.name}');
    media = file.name;
    backendState.duration = const Duration(minutes: 2);
    backendState.position = Duration.zero;
    trace.add('open-done:${file.name}');
  }

  @override
  Future<void> seek(Duration position) async {
    trace.add('seek:$media:${position.inSeconds}');
    backendState.position = position;
  }
}

void main() {
  group('PlaybackLoadedGeneration', () {
    test('运行期错误不清代次, 只有成功装载才前进', () {
      final generation = PlaybackLoadedGeneration();
      const file = FileItem(type: ContentType.video, name: 'a', uri: '/a.mp4');

      expect(generation.update(ready: false, key: null), 0);
      // 第一次成功装载
      expect(generation.update(ready: true, key: (file, 0, 1)), 1);
      // 同一次装载里的重复 build / 时长变化
      expect(generation.update(ready: true, key: (file, 0, 1)), 1);
      // 运行期错误: isReady 变 false, 代际没变
      expect(generation.update(ready: false, key: null), 1);
      // 清错重试: 还是同一次装载, 代次不能前进 (否则会重放恢复)
      expect(generation.update(ready: true, key: (file, 0, 1)), 1);
      // 重新 open: 新代际, 代次前进
      expect(generation.update(ready: true, key: (file, 0, 2)), 2);
      // 换项
      expect(generation.update(ready: true, key: (file, 1, 3)), 3);
    });
  });

  testWidgets('运行期错误后清错重试不重放历史 seek', (tester) async {
    const file = FileItem(
      type: ContentType.video,
      name: 'clip',
      uri: '/clip.mp4',
    );
    final historyStore = HistoryStore(
      persistence: JsonPersistence<HistoryState>(
        store: _MemoryStore(),
        key: 'history',
        fromJson: HistoryState.fromJson,
        toJson: (state) => state.toJson(),
      ),
    );
    StoreLocator().put(HistoryStore, historyStore);
    await tester.pump();
    await historyStore.ready;
    final initialHistoryWrite = historyStore.add(
      Progress(
        dateTime: DateTime.utc(2026),
        position: const Duration(seconds: 30),
        duration: const Duration(minutes: 2),
        file: file,
      ),
    );
    await tester.pump();
    await initialHistoryWrite;

    final player = _Player();
    final session = PlaybackLoadSession();
    final errors = StreamController<String>.broadcast();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.idle();
      final cleanup = () async {
        session.dispose();
        await errors.close();
        final locator = StoreLocator();
        await locator.delete(HistoryStore);
        await locator.dispose();
      }();
      await tester.pump();
      await tester.idle();
      await cleanup;
    });

    Future<void> loadEntry() => session.load(
      identity: (file, 0),
      errors: errors.stream,
      ready: () async {},
      open: () => player.openEntry(file),
      firstFrame: () async {},
      play: () async {},
      shouldPlay: () => false,
    );

    await tester.pumpWidget(
      HookBuilder(
        builder: (_) {
          useListenable(session);
          usePlaybackEntryEffect(
            file: file,
            entryIndex: 0,
            load: () => unawaited(loadEntry()),
            stop: () {},
            invalidate: session.invalidate,
          );
          final history =
              useStream(historyStore.stream).data ?? historyStore.state;
          // 与 usePlayerEngine 同口径: 错误也算"未就绪"。
          final bool isReady =
              session.loadedIdentity == (file, 0) &&
              !session.initializing &&
              !session.hasError;
          // 与 usePlayerEngine 同口径: 成功装载代次。
          final int loadGeneration = useMemoized(PlaybackLoadedGeneration.new)
              .update(ready: isReady, key: (file, 0, session.generation));
          usePlayerProgress(
            player: player,
            file: file,
            entryIndex: 0,
            isReady: isReady,
            ownsCurrentMedia: () => session.loadedIdentity == (file, 0),
            duration: player.state.duration,
            alwaysPlayFromBeginning: false,
            history: history.history,
            loadGeneration: loadGeneration,
          );
          return const SizedBox.shrink();
        },
      ),
    );
    await tester.pump();
    await tester.pump();

    final seeks = player.trace.where((event) => event.startsWith('seek:'));
    expect(seeks, ['seek:clip:30']);
    expect(player.state.position, const Duration(seconds: 30));

    // 播放中后端报错: 运行期错误, 媒体与位置都还在。
    errors.add('backend error');
    await tester.pump();
    await tester.pump();
    expect(
      player.trace.where((event) => event.startsWith('seek:')),
      hasLength(1),
    );

    // 用户点「重试」: 只清错误, 不重新 open。
    session.clearRuntimeError();
    await tester.pump();
    await tester.pump();
    expect(
      player.trace.where((event) => event.startsWith('seek:')),
      hasLength(1),
      reason: '清错重试续的是同一份媒体, 不能把进度再 seek 回历史点',
    );
    expect(
      player.state.position,
      const Duration(seconds: 30),
      reason: '位置应该停在用户看到的地方, 而不是再次 seek 后仍是历史点',
    );

    // 真正重新装载 (装载失败后重试 / 重新 open): 新代次, 照常恢复历史。
    unawaited(loadEntry());
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(
      player.trace.where((event) => event.startsWith('seek:')),
      hasLength(2),
      reason: '重新装载是新代次, 恢复动作应该照常执行一次',
    );
    expect(player.state.position, const Duration(seconds: 30));
  });
}
