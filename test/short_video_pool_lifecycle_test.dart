import 'package:flutter/widgets.dart';

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:iris/models/file.dart';
import 'package:iris/pages/player/short_video/short_video_pool.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class _State implements PlayerState {
  @override
  bool playing = false;
  @override
  Duration get duration => const Duration(minutes: 1);
  @override
  Duration get position => const Duration(seconds: 15);
  @override
  VideoParams get videoParams =>
      const VideoParams(w: 1920, h: 1080, dw: 1920, dh: 1080);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Streams implements PlayerStream {
  _Streams(this.errors);
  final Stream<String> errors;
  @override
  Stream<String> get error => errors;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Player implements Player {
  final errors = StreamController<String>.broadcast(sync: true);
  final _state = _State();
  int plays = 0;
  Completer<void>? playGate;
  @override
  PlayerState get state => _state;
  @override
  PlayerStream get stream => _Streams(errors.stream);
  @override
  Future<void> play() async {
    plays++;
    final gate = playGate;
    if (gate != null) await gate.future;
    _state.playing = true;
  }

  @override
  Future<void> pause() async {
    _state.playing = false;
  }

  @override
  Future<void> stop() async {
    _state.playing = false;
  }

  @override
  Future<void> dispose() async {
    await errors.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PendingCancellation extends Fake implements StreamSubscription<String> {
  _PendingCancellation(this.done);
  final Completer<void> done;
  @override
  Future<void> cancel() => done.future;
}

class _Video implements VideoController {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PlayQueueItem _item(String uri) => PlayQueueItem(
  index: 0,
  file: FileItem(name: uri, uri: uri, type: ContentType.video),
);
ShortVideoSlot _slot() =>
    ShortVideoSlot(player: _Player(), controller: _Video());

void main() {
  testWidgets('late play cannot keep sounding after the queue is cleared', (
    tester,
  ) async {
    final slot = _slot();
    final player = slot.player as _Player;
    final gate = player.playGate = Completer<void>();
    final pool = ShortVideoPool(
      buildMedia: (file) => Media(file.uri),
      initialSlots: [slot],
      loadSlot: (_, _) async {},
      writeProgress: (_) async {},
    );
    pool.reconcile(0, [_item('/a.mp4')]);
    pool.applyPending();
    await tester.pump();
    expect(player.plays, 1);
    pool.reconcile(-1, const []);
    pool.applyPending();
    await tester.pump();
    gate.complete();
    await tester.pump();
    expect(player.state.playing, isFalse);
    pool.dispose();
  });

  testWidgets(
    'replacing a paused queue resets pause even when slot is reused',
    (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      final slot = _slot();
      final pool = ShortVideoPool(
        buildMedia: (file) => Media(file.uri),
        initialSlots: [slot],
        writeProgress: (_) async {},
        loadSlot: (_, _) async {},
      );
      pool.reconcile(0, [_item('/a.mp4')]);
      pool.applyPending();
      await tester.pump();
      await tester.pump();
      expect(
        (slot.player as _Player).plays,
        1,
        reason: 'first media was played before pausing',
      );
      expect(slot.initializing, isFalse);
      pool.userPaused = true;
      await slot.player.pause();
      pool.reconcile(0, [_item('/b.mp4')]);
      pool.applyPending();
      expect(pool.userPaused, isFalse);
      await tester.pump();
      await tester.pump();
      expect(slot.loadedFile!.uri, '/b.mp4');
      expect((slot.player as _Player).plays, 2);
      pool.dispose();
      await tester.pump();
    },
  );

  testWidgets('old error subscription cleanup cannot block a new media load', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    final gate = Completer<void>();
    final slot = _slot();
    final pool = ShortVideoPool(
      buildMedia: (file) => Media(file.uri),
      initialSlots: [slot],
      loadSlot: (_, _) async {},
      writeProgress: (_) async {},
    );
    pool.reconcile(0, [_item('/old.mp4')]);
    pool.applyPending();
    await tester.pump();
    expect((slot.player as _Player).plays, 1);
    slot.errorSubscription = _PendingCancellation(gate);
    pool.reconcile(0, [_item('/new.mp4')]);
    pool.applyPending();
    await tester.pump();
    expect((slot.player as _Player).plays, 2);
    expect(gate.isCompleted, isFalse);
    gate.complete();
    pool.dispose();
    await tester.pump();
  });

  testWidgets('backend errors during loading become retryable slot errors', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    final gate = Completer<void>();
    final slot = _slot();
    final pool = ShortVideoPool(
      buildMedia: (file) => Media(file.uri),
      initialSlots: [slot],
      writeProgress: (_) async {},
      loadSlot: (_, _) => gate.future,
    );
    pool.reconcile(0, [_item('/broken.mp4')]);
    pool.applyPending();
    await tester.pump();
    (slot.player as _Player).errors.add('cannot decode');
    gate.complete();
    await tester.pump();
    expect(slot.error, 'cannot decode');
    // 装载期错误: 卡片显示「无法播放」并带一行可读原因。
    expect(slot.errorDetail, 'cannot decode');
    expect(slot.errorIsRuntime, isFalse);
    expect(slot.initializing, isFalse);
    expect(slot.played, isFalse);
    expect((slot.player as _Player).plays, 0);
    pool.dispose();
    await tester.pump();
  });

  testWidgets('a backend error after playback starts keeps the media', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    final slot = _slot();
    final pool = ShortVideoPool(
      buildMedia: (file) => Media(file.uri),
      initialSlots: [slot],
      writeProgress: (_) async {},
      loadSlot: (_, _) async {},
    );
    pool.reconcile(0, [_item('/a.mp4')]);
    pool.applyPending();
    await tester.pump();
    expect((slot.player as _Player).plays, 1);
    expect(slot.played, isTrue);

    // 播放中停下后的后端报错 = 运行期中断: 不能把槽位清成「未装载」,
    // 否则重试会重新 open (重建纹理), 反而放大 media_kit 的纹理竞态。
    await slot.player.pause();
    (slot.player as _Player).errors.add('audio device lost');
    await tester.pump();
    expect(slot.error, 'audio device lost');
    expect(slot.errorIsRuntime, isTrue);
    expect(slot.feedIndex, 0);
    expect(slot.loadedFile!.uri, '/a.mp4');

    // 重试 = 清掉错误并按原媒体续播, 不重新装载。
    pool.clearError(slot);
    expect(slot.error, isNull);
    expect(slot.errorIsRuntime, isFalse);
    expect(slot.loadedFile!.uri, '/a.mp4');
    pool.dispose();
    await tester.pump();
  });

  testWidgets('errors reported while playback continues are ignored', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    final slot = _slot();
    final pool = ShortVideoPool(
      buildMedia: (file) => Media(file.uri),
      initialSlots: [slot],
      writeProgress: (_) async {},
      loadSlot: (_, _) async {},
    );
    pool.reconcile(0, [_item('/a.mp4')]);
    pool.applyPending();
    await tester.pump();
    expect(slot.player.state.playing, isTrue);

    // mpv 的日志级 error 里混着解码器/音频设备的瞬时告警: 画面还在播,
    // 就不能拿一张「无法播放」卡片盖住它, 也不能作废这次 open。
    (slot.player as _Player).errors.add('vd: hardware decoder failed');
    await tester.pump();
    expect(slot.error, isNull);
    expect(slot.initializing, isFalse);
    expect(slot.played, isTrue);
    pool.dispose();
    await tester.pump();
  });

  test('flush waits for prior in-flight slot writes', () async {
    final gate = Completer<void>();
    final slot = _slot()
      ..loadedFile = _item('/a.mp4').file
      ..played = true;
    var completed = false;
    final pool = ShortVideoPool(
      buildMedia: (file) => Media(file.uri),
      initialSlots: [slot],
      writeProgress: (_) => gate.future,
    );
    final save = pool.saveSlotProgress(slot);
    final flush = pool.flushPendingSaves().then((_) {
      completed = true;
    });
    await Future<void>.delayed(Duration.zero);
    expect(completed, isFalse);
    gate.complete();
    await Future.wait([save, flush]);
    expect(completed, isTrue);
    slot.played = false;
    pool.dispose();
  });

  test(
    'content URIs without recorded durable grants never write history',
    () async {
      final slot = _slot()
        ..loadedFile = _item('content://provider/1').file
        ..played = true;
      var writes = 0;
      final pool = ShortVideoPool(
        buildMedia: (file) => Media(file.uri),
        initialSlots: [slot],
        writeProgress: (_) async {
          writes++;
        },
      );
      await pool.saveSlotProgress(slot);
      expect(writes, 0);
      pool.dispose();
    },
  );

  testWidgets('shuffle reorder keeps the active slot instead of reopening', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    final slot = _slot();
    final pool = ShortVideoPool(
      buildMedia: (file) => Media(file.uri),
      initialSlots: [slot],
      writeProgress: (_) async {},
      loadSlot: (_, _) async {},
    );
    final items = [
      for (var i = 0; i < 3; i++)
        PlayQueueItem(
          index: i,
          file: FileItem(
            name: '/v$i.mp4',
            uri: '/v$i.mp4',
            type: ContentType.video,
          ),
        ),
    ];
    pool.reconcile(1, items);
    pool.applyPending();
    await tester.pump();
    expect(slot.player.state.playing, isTrue);
    final playsBefore = (slot.player as _Player).plays;
    final tokenBefore = slot.token;
    final shuffled = [items[1], items[2], items[0]];
    pool.reconcile(0, shuffled);
    expect(slot.feedIndex, 0);
    expect(slot.token, tokenBefore);
    expect(slot.initializing, isFalse);
    expect((slot.player as _Player).plays, playsBefore);
    await tester.pump();
    pool.dispose();
    await tester.pump();
  });

  test('a failed progress write does not drop the rest of the batch', () async {
    var writes = 0;
    final first = _slot()
      ..loadedFile = _item('/a.mp4').file
      ..played = true;
    final second = _slot()
      ..loadedFile = PlayQueueItem(
        index: 1,
        file: FileItem(name: '/b.mp4', uri: '/b.mp4', type: ContentType.video),
      ).file
      ..played = true;
    final pool = ShortVideoPool(
      buildMedia: (file) => Media(file.uri),
      initialSlots: [first, second],
      writeProgress: (progress) async {
        writes++;
        if (progress.file.uri == '/a.mp4') {
          throw StateError('disk full');
        }
      },
    );
    final firstSave = pool.saveSlotProgress(first);
    final secondSave = pool.saveSlotProgress(second);
    await expectLater(firstSave, throwsA(isA<StateError>()));
    // 第二条的保存会在第一条失败之后继续写（不能因同批失败被丢弃）；
    // 同一批的错误只从第一个保存调用返回，第二个调用只等同一批完成。
    await secondSave;
    expect(writes, 2);
    pool.dispose();
  });

  testWidgets('clearing the queue silences the old active slot immediately', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    final slot = _slot();
    final pool = ShortVideoPool(
      buildMedia: (file) => Media(file.uri),
      initialSlots: [slot],
      writeProgress: (_) async {},
      loadSlot: (_, _) async {},
    );
    pool.reconcile(0, [_item('/a.mp4')]);
    pool.applyPending();
    await tester.pump();
    expect(slot.player.state.playing, isTrue);
    pool.reconcile(-1, const []);
    expect(slot.player.state.playing, isFalse);
    await tester.pump();
    pool.dispose();
    await tester.pump();
  });
}
