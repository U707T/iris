import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris/models/file.dart';
import 'package:iris/pages/player/short_video/short_video_feed_widgets.dart';
import 'package:iris/pages/player/short_video/short_video_pool.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class _State extends Fake implements PlayerState {
  @override
  VideoParams get videoParams => const VideoParams(w: 1280, h: 720);
  @override
  int? get width => null;
  @override
  int? get height => null;
  @override
  bool get playing => false;
}

class _Streams extends Fake implements PlayerStream {
  @override
  Stream<VideoParams> videoParams = const Stream.empty();
  @override
  Stream<int?> get width => const Stream.empty();
  @override
  Stream<int?> get height => const Stream.empty();
  @override
  Stream<bool> get playing => const Stream.empty();
}

class _Player extends Fake implements Player {
  @override
  PlayerState get state => _State();
  @override
  final _Streams stream = _Streams();
}

class _Output extends Fake implements PlatformVideoController {
  @override
  final id = ValueNotifier<int?>(7);
  @override
  final rect = ValueNotifier<Rect?>(const Rect.fromLTWH(0, 0, 1280, 720));
}

class _Controller extends Fake implements VideoController {
  @override
  final _Player player = _Player();
  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);
}

const _a = FileItem(type: ContentType.video, name: 'a.mp4', uri: '/a.mp4');
const _b = FileItem(type: ContentType.video, name: 'b.mp4', uri: '/b.mp4');
const _item = PlayQueueItem(file: _b, index: 8);

Future<void> _pump(WidgetTester tester, ShortVideoSlot? slot) =>
    tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 360,
          height: 640,
          child: ShortVideoPoolPage(slot: slot, item: _item, feedIndex: 1),
        ),
      ),
    );

// This direct child paints after the renderer; do not count Video's own fill.
Finder _cover() => find.descendant(
  of: find.byType(ShortVideoPoolPage),
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is Positioned &&
        widget.child is ColoredBox &&
        (widget.child as ColoredBox).color == const Color(0xFF000000),
  ),
);

void main() {
  testWidgets('Windows keeps coded-only clips visible across slot reuse', (
    tester,
  ) async {
    final controller = _Controller();
    final params = StreamController<VideoParams>.broadcast(sync: true);
    controller.player.stream.videoParams = params.stream;
    final output = _Output();
    controller.notifier.value = output;
    final slot =
        ShortVideoSlot(player: controller.player, controller: controller)
          ..feedIndex = 1
          ..loadedFile = _b;
    await _pump(tester, slot);
    expect(find.byType(Texture), findsOneWidget);
    for (final next in const [
      VideoParams(dw: 1280, dh: 720),
      VideoParams(w: 1280, h: 720),
    ]) {
      params.add(const VideoParams());
      await tester.pump();
      expect(find.byType(Texture), findsNothing);
      params.add(next);
      await tester.pump();
      expect(find.byType(Texture), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await params.close();
    controller.notifier.dispose();
    output.id.dispose();
    output.rect.dispose();
  }, skip: !Platform.isWindows);

  testWidgets('recycled media stays covered without remounting its renderer', (
    tester,
  ) async {
    final controller = _Controller();
    final slot =
        ShortVideoSlot(player: controller.player, controller: controller)
          ..feedIndex = 1
          ..loadedFile = _b
          ..initializing = true
          ..pendingOpen = true;
    await _pump(tester, slot);
    expect(find.byType(Video), findsOneWidget);
    expect(_cover(), findsOneWidget);
    final renderer = tester.element(find.byType(Video));

    slot.pendingOpen = false;
    await _pump(tester, slot);
    expect(
      _cover(),
      findsOneWidget,
      reason: 'open started is not load completion',
    );
    expect(tester.element(find.byType(Video)), same(renderer));

    slot.initializing = false;
    await _pump(tester, slot);
    expect(_cover(), findsNothing);
    expect(tester.element(find.byType(Video)), same(renderer));

    slot.error = 'failed to decode';
    await _pump(tester, slot);
    expect(_cover(), findsOneWidget);
    expect(tester.element(find.byType(Video)), same(renderer));
    await tester.pumpWidget(const SizedBox.shrink());
    controller.notifier.dispose();
  });

  testWidgets(
    'wrong file, wrong page and absent slot never expose another video',
    (tester) async {
      final controller = _Controller();
      final slot =
          ShortVideoSlot(player: controller.player, controller: controller)
            ..feedIndex = 1
            ..loadedFile = _a;
      await _pump(tester, slot);
      expect(_cover(), findsOneWidget);
      slot.loadedFile = _b;
      slot.feedIndex = 0;
      await _pump(tester, slot);
      expect(_cover(), findsOneWidget);
      slot.feedIndex = 1;
      await _pump(tester, slot);
      expect(_cover(), findsNothing);
      await _pump(tester, null);
      expect(find.byType(Video), findsNothing);
      expect(
        find.byType(ShortVideoFeedVideo),
        findsNothing,
        reason: 'a pool page must not borrow the active player as a fallback',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      controller.notifier.dispose();
    },
  );
}
