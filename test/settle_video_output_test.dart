import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:iris/utils/settle_video_output.dart';
import 'package:media_kit/media_kit.dart';

class _State implements PlayerState {
  @override
  bool playing = false;
  @override
  VideoParams videoParams = const VideoParams();
  @override
  Duration position = Duration.zero;
  @override
  Duration get duration => const Duration(minutes: 1);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Streams implements PlayerStream {
  _Streams(this.params);
  final Stream<VideoParams> params;
  @override
  Stream<VideoParams> get videoParams => params;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Player implements Player {
  final params = StreamController<VideoParams>.broadcast();
  final seeks = <Duration>[];
  Future<void> Function(Duration)? onSeek;
  final _state = _State();

  @override
  _State get state => _state;

  @override
  PlayerStream get stream => _Streams(params.stream);

  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
    await onSeek?.call(position);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const codedOnly = VideoParams(w: 1280, h: 720);
  const complete = VideoParams(w: 1280, h: 720, dw: 720, dh: 1280, rotate: 90);
  const firstWait = Duration(milliseconds: 30);
  const nudgeWait = Duration(milliseconds: 30);

  test('coded and display pairs are told apart', () {
    expect(hasCompleteDisplaySize(const VideoParams()), isFalse);
    expect(hasCompleteDisplaySize(codedOnly), isFalse);
    expect(hasCompleteDisplaySize(const VideoParams(dw: 720, dh: 0)), isFalse);
    expect(hasCompleteDisplaySize(complete), isTrue);
  });

  test('a complete display size settles without waiting or seeking', () async {
    final player = _Player();
    addTearDown(player.params.close);
    player.state.videoParams = complete;
    final watch = Stopwatch()..start();
    expect(
      await settleVideoOutput(
        player,
        firstWait: firstWait,
        nudgeWait: nudgeWait,
      ),
      isTrue,
    );
    watch.stop();
    expect(player.seeks, isEmpty);
    expect(watch.elapsed, lessThan(firstWait));
    expect(player.params.hasListener, isFalse);
  });

  test('a display size arriving on its own needs no decode nudge', () async {
    final player = _Player();
    addTearDown(player.params.close);
    player.state.videoParams = codedOnly;
    final settled = settleVideoOutput(
      player,
      firstWait: firstWait,
      nudgeWait: nudgeWait,
    );
    player.params.add(complete);
    expect(await settled, isTrue);
    expect(player.seeks, isEmpty);
    expect(player.params.hasListener, isFalse);
  });

  test(
    'a paused preload is nudged once so the decoder resolves the size',
    () async {
      final player = _Player();
      addTearDown(player.params.close);
      player.state.videoParams = codedOnly;
      player.state.position = const Duration(seconds: 7);
      player.onSeek = (_) async => player.params.add(complete);
      expect(
        await settleVideoOutput(
          player,
          firstWait: firstWait,
          nudgeWait: nudgeWait,
        ),
        isTrue,
      );
      expect(player.seeks, [const Duration(seconds: 7)]);
      expect(player.params.hasListener, isFalse);
    },
  );

  test('an already playing slot is never seeked', () async {
    final player = _Player();
    addTearDown(player.params.close);
    player.state.videoParams = codedOnly;
    player.state.playing = true;
    expect(
      await settleVideoOutput(
        player,
        firstWait: firstWait,
        nudgeWait: nudgeWait,
      ),
      isFalse,
    );
    expect(player.seeks, isEmpty);
    expect(player.params.hasListener, isFalse);
  });

  test(
    'a slot that became visible stops waiting for the display size',
    () async {
      final player = _Player();
      addTearDown(player.params.close);
      player.state.videoParams = codedOnly;
      final watch = Stopwatch()..start();
      expect(
        await settleVideoOutput(
          player,
          firstWait: firstWait,
          nudgeWait: nudgeWait,
          isBackground: () => false,
        ),
        isFalse,
      );
      watch.stop();
      expect(player.seeks, isEmpty);
      expect(watch.elapsed, lessThan(firstWait + nudgeWait));
      expect(player.params.hasListener, isFalse);
    },
  );

  test(
    'a slot that never reports a display size gives up after the nudge',
    () async {
      final player = _Player();
      addTearDown(player.params.close);
      player.state.videoParams = codedOnly;
      final watch = Stopwatch()..start();
      expect(
        await settleVideoOutput(
          player,
          firstWait: firstWait,
          nudgeWait: nudgeWait,
        ),
        isFalse,
      );
      watch.stop();
      expect(player.seeks, hasLength(1));
      expect(
        watch.elapsed,
        greaterThanOrEqualTo(
          firstWait + nudgeWait - const Duration(milliseconds: 10),
        ),
      );
    },
  );
}
