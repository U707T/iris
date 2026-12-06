import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris/models/player.dart';
import 'package:iris/pages/player/gesture/seek_session.dart';

/// seek 落定后补一次进度写盘（B5）：
/// - 松手后（画面落定、续播之后）触发一次 onSettled；
/// - 连续拖动 / 反复拖进度条不能每次落定都写盘，按间隔节流；
/// - 节流不吞掉「第一次」——拖到 1:30:00 立刻被杀正好最需要这条。
MediaPlayer _player() => MediaPlayer(
  isInitializing: false,
  isPlaying: false,
  position: const Duration(seconds: 40),
  duration: const Duration(minutes: 2),
  buffer: Duration.zero,
  width: 0,
  height: 0,
  saveProgress: () async {},
  play: () async {},
  pause: () async {},
  backward: (_) async {},
  forward: (_) async {},
  stepBackward: () async {},
  stepForward: () async {},
  seek: (_) async {},
);

void main() {
  late ValueNotifier<Duration?> preview;
  late MediaPlayer player;

  setUp(() {
    preview = ValueNotifier(null);
    player = _player();
  });

  tearDown(() => preview.dispose());

  SeekSession build({
    required Future<void> Function() onSettled,
    Duration settleSaveInterval = const Duration(seconds: 8),
  }) => SeekSession(
    readPlayer: () => player,
    preview: preview,
    onSettled: onSettled,
    settleSaveInterval: settleSaveInterval,
    settleDelay: const Duration(milliseconds: 10),
  );

  test('松手落定后补一次进度写盘', () async {
    var saves = 0;
    final session = build(onSettled: () async => saves++);

    session.start(const Duration(seconds: 5));
    session.seekTo(const Duration(seconds: 90));
    session.end();
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(saves, 1);
  });

  test('节流：间隔内连续落定只写一次', () async {
    var saves = 0;
    final session = build(
      onSettled: () async => saves++,
      // 用小时做间隔：两次拖动必然落在同一个节流窗口里
      settleSaveInterval: const Duration(hours: 1),
    );

    session.start(const Duration(seconds: 5));
    session.seekTo(const Duration(seconds: 30));
    session.end();
    await Future<void>.delayed(const Duration(milliseconds: 200));

    session.start(const Duration(seconds: 30));
    session.seekTo(const Duration(seconds: 60));
    session.end();
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(saves, 1, reason: '连续拖动会写爆，必须节流');
  });

  test('写盘发生在 seek 落定之后（崩溃时别把旧位置当新位置存）', () async {
    final order = <String>[];
    final player = MediaPlayer(
      isInitializing: false,
      isPlaying: false,
      position: Duration.zero,
      duration: const Duration(minutes: 2),
      buffer: Duration.zero,
      width: 0,
      height: 0,
      saveProgress: () async {},
      play: () async {},
      pause: () async {},
      backward: (_) async {},
      forward: (_) async {},
      stepBackward: () async {},
      stepForward: () async {},
      seek: (target) async => order.add('seek:${target.inSeconds}'),
    );
    final preview = ValueNotifier<Duration?>(null);
    final session = SeekSession(
      readPlayer: () => player,
      preview: preview,
      onSettled: () async => order.add('save'),
      settleDelay: const Duration(milliseconds: 10),
    );

    session.start(const Duration(seconds: 5));
    session.seekTo(const Duration(seconds: 90));
    session.end();
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(order, ['seek:90', 'save']);
    session.dispose();
    preview.dispose();
  });
}
