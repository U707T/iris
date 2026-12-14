import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris/utils/wait_for_first_frame.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/windows_video_size.dart';

void main() {
  const ready = VideoParams(dw: 720, dh: 1280);
  const timeout = Duration(seconds: 1);

  test('Windows uses complete pairs and rotates only when specified', () {
    expect(windowsVideoSize(const VideoParams(dw: 720, h: 480)), isNull);
    final coded = windowsVideoSize(const VideoParams(w: 1280, h: 720))!;
    expect([coded.x, coded.y], [1280, 720]);
    final display = windowsVideoSize(
      const VideoParams(w: 720, h: 480, dw: 854, dh: 480, rotate: 90),
    )!;
    expect([display.x, display.y], [480, 854]);
  });

  test('Windows placeholder texture cannot release playback', () async {
    final texture = ValueNotifier<Rect?>(const Rect.fromLTWH(0, 0, 1, 1));
    addTearDown(texture.dispose);
    var completed = false;
    final wait = waitForVideoOutput(
      firstFrame: Future.value(),
      current: () => const VideoParams(w: 720, h: 1280),
      changes: const Stream.empty(),
      texture: texture,
      timeout: timeout,
    ).then((_) => completed = true);
    await Future<void>.delayed(Duration.zero);
    expect(completed, isFalse);
    texture.value = const Rect.fromLTWH(0, 0, 720, 1280);
    await wait;
    expect(completed, isTrue);
  });

  test('a previous first frame cannot release a reused player', () async {
    final params = StreamController<VideoParams>.broadcast();
    addTearDown(params.close);
    var completed = false;
    final wait = waitForVideoOutput(
      firstFrame: Future.value(),
      current: () => const VideoParams(),
      changes: params.stream,
      timeout: timeout,
    ).then((_) => completed = true);
    params.add(const VideoParams(dw: 720, dh: 0));
    await Future<void>.delayed(Duration.zero);
    expect(completed, isFalse);
    params.add(ready);
    await wait;
    expect(params.hasListener, isFalse);
  });

  test(
    'dimensions already received still require controller readiness',
    () async {
      final frame = Completer<void>();
      var completed = false;
      final wait = waitForVideoOutput(
        firstFrame: frame.future,
        current: () => ready,
        changes: const Stream.empty(),
        timeout: timeout,
      ).then((_) => completed = true);
      await Future<void>.delayed(Duration.zero);
      expect(completed, isFalse);
      frame.complete();
      await wait;
    },
  );

  test(
    'Windows waits for the new rotated surface, not the previous clip',
    () async {
      final params = StreamController<VideoParams>.broadcast();
      final texture = ValueNotifier<Rect?>(
        const Rect.fromLTWH(0, 0, 1920, 1080),
      );
      addTearDown(params.close);
      addTearDown(texture.dispose);
      var completed = false;
      final wait = waitForVideoOutput(
        firstFrame: Future.value(),
        current: () => const VideoParams(),
        changes: params.stream,
        texture: texture,
        timeout: timeout,
      ).then((_) => completed = true);
      params.add(const VideoParams(w: 1280, h: 720));
      params.add(const VideoParams(dw: 1280, dh: 720, rotate: 90));
      await Future<void>.delayed(Duration.zero);
      expect(completed, isFalse);
      texture.value = const Rect.fromLTWH(0, 0, 1280, 720);
      await Future<void>.delayed(Duration.zero);
      expect(completed, isFalse);
      texture.value = const Rect.fromLTWH(0, 0, 720, 1280);
      await wait;
      expect(params.hasListener, isFalse);
    },
  );

  test(
    'Windows accepts the proportional software fallback for portrait 4K',
    () async {
      final texture = ValueNotifier<Rect?>(
        const Rect.fromLTWH(0, 0, 607, 1080),
      );
      addTearDown(texture.dispose);
      await waitForVideoOutput(
        firstFrame: Future.value(),
        current: () => const VideoParams(w: 2160, h: 3840),
        changes: const Stream.empty(),
        texture: texture,
        timeout: timeout,
      );
    },
  );

  test('missing dimensions time out and release the listener', () async {
    final params = StreamController<VideoParams>.broadcast();
    addTearDown(params.close);
    await expectLater(
      waitForVideoOutput(
        firstFrame: Future.value(),
        current: () => const VideoParams(),
        changes: params.stream,
        timeout: Duration.zero,
      ),
      throwsA(isA<TimeoutException>()),
    );
    expect(params.hasListener, isFalse);
  });
}
