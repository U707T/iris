import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris/models/file.dart';
import 'package:iris/pages/player/short_video/short_video_player.dart';
import 'package:iris/pages/player/short_video/short_video_pool.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class _Player extends Fake implements Player {
  final rates = <double>[];
  final volumes = <double>[];
  @override
  Future<void> setRate(double rate) async => rates.add(rate);
  @override
  Future<void> setVolume(double volume) async => volumes.add(volume);
}

class _Output extends Fake implements PlatformVideoController {}

class _Controller extends Fake implements VideoController {
  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);
}

void main() {
  testWidgets('settings wait for output but remain live during open', (
    tester,
  ) async {
    final player = _Player();
    final controller = _Controller();
    addTearDown(controller.notifier.dispose);
    final slot = ShortVideoSlot(player: player, controller: controller)
      ..loadedFile = const FileItem(
        type: ContentType.video,
        name: 'a.mp4',
        uri: '/a.mp4',
      )
      ..initializing = true;
    Future<void> pump(double rate, double volume) => tester.pumpWidget(
      HookBuilder(
        builder: (_) {
          useShortVideoPlaybackSettings([slot], rate: rate, volume: volume);
          return const SizedBox.shrink();
        },
      ),
    );
    await pump(1, 80);
    await pump(1.25, 60);
    expect(player.rates, isEmpty);
    expect(player.volumes, isEmpty);
    controller.notifier.value = _Output();
    await pump(2, 0);
    await pump(2, 0);
    expect(player.rates, [2]);
    expect(player.volumes, [0]);
  });
}
