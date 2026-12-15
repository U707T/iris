import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_zustand/flutter_zustand.dart';
import 'package:iris/hooks/player/use_focus_pause.dart';
import 'package:iris/models/player.dart';
import 'package:iris/models/store/app_state.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_player_ui_store.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _FakePlayback {
  _FakePlayback({bool playing = true}) : isPlaying = ValueNotifier(playing);

  final ValueNotifier<bool> isPlaying;
  int playCalls = 0;
  int pauseCalls = 0;

  MediaPlayer buildPlayer() => MediaPlayer(
    isInitializing: false,
    isPlaying: isPlaying.value,
    position: Duration.zero,
    duration: const Duration(minutes: 1),
    buffer: Duration.zero,
    width: 1920,
    height: 1080,
    saveProgress: () async {},
    play: () async {
      playCalls++;
      // 与真实播放器一样异步回报播放状态，避免在 hook effect 的
      // build 阶段同步触发上层 setState。
      await Future<void>.microtask(() {});
      isPlaying.value = true;
    },
    pause: () async {
      pauseCalls++;
      await Future<void>.microtask(() {});
      isPlaying.value = false;
    },
    backward: (_) async {},
    forward: (_) async {},
    stepBackward: () async {},
    stepForward: () async {},
    seek: (_) async {},
  );
}

class _Harness extends HookWidget {
  const _Harness();

  @override
  Widget build(BuildContext context) {
    useFocusPause(mediaKey: 'clip.mp4');
    return const SizedBox.shrink();
  }
}

class _PlaybackHost extends StatelessWidget {
  const _PlaybackHost(this.playback);

  final _FakePlayback playback;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: playback.isPlaying,
      builder: (context, _, _) => Provider<MediaPlayer>.value(
        value: playback.buildPlayer(),
        child: const _Harness(),
      ),
    );
  }
}

Future<void> _sendWindowEvent(String eventName) async {
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        'window_manager',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('onEvent', {'eventName': eventName}),
        ),
        null,
      );
}

/// 真实的 window_manager 窗口事件 -> useFocusPause -> 播放器 play / pause。
///
/// 用假播放器验证接线与状态机，不涉及真实 libmpv 解码或 Windows 窗口。
/// 四个场景共用一个 StoreScope：flutter_zustand 销毁 store 是异步的，
/// 每个 testWidgets 单独重建 root 会让下一个用例碰到正在关闭的 store。
void main() {
  late Directory supportDir;

  setUpAll(() async {
    supportDir = await Directory.systemTemp.createTemp('iris_focus_pause_hook');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => supportDir.path,
        );
    await useAppStore().ready;
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
  });

  testWidgets('窗口失焦暂停的完整状态机', (tester) async {
    int scenario = 0;

    Future<_FakePlayback> mount({
      bool playing = true,
      bool pictureInPicture = false,
    }) async {
      useAppStore().set(const AppState(pauseOnFocusLoss: true));
      usePlayerUiStore().updatePictureInPicture(pictureInPicture);
      final playback = _FakePlayback(playing: playing);
      await tester.pumpWidget(
        StoreScope(
          child: MaterialApp(
            home: KeyedSubtree(
              key: ValueKey(scenario++),
              child: _PlaybackHost(playback),
            ),
          ),
        ),
      );
      await tester.pump();
      return playback;
    }

    // 1. 正常失焦暂停，重新聚焦续播。
    var playback = await mount();
    await _sendWindowEvent('blur');
    await tester.pump();
    await tester.pump();
    expect(playback.pauseCalls, 1);
    expect(playback.isPlaying.value, isFalse);

    await _sendWindowEvent('focus');
    await tester.pump();
    expect(playback.playCalls, 1);
    expect(playback.isPlaying.value, isTrue);

    // 2. 播放器原本就暂停时，失焦和聚焦都不改变它。
    playback = await mount(playing: false);
    await _sendWindowEvent('blur');
    await tester.pump();
    expect(playback.pauseCalls, 0);

    await _sendWindowEvent('focus');
    await tester.pump();
    expect(playback.playCalls, 0);
    expect(playback.isPlaying.value, isFalse);

    // 3. 画中画小窗失焦时继续播放。
    playback = await mount(pictureInPicture: true);
    await _sendWindowEvent('blur');
    await tester.pump();
    expect(playback.pauseCalls, 0);
    expect(playback.isPlaying.value, isTrue);

    await _sendWindowEvent('focus');
    await tester.pump();
    expect(playback.playCalls, 0);

    // 4. 失焦之后才开始的播放也会被暂停；聚焦后照常续播。
    playback = await mount(playing: false);
    await _sendWindowEvent('blur');
    await tester.pump();
    expect(playback.pauseCalls, 0);

    // 例如打开文件后等首帧，首帧就绪时窗口已经在别的应用上。
    playback.isPlaying.value = true;
    await tester.pump();
    await tester.pump();
    expect(playback.pauseCalls, 1);
    expect(playback.isPlaying.value, isFalse);

    await _sendWindowEvent('focus');
    await tester.pump();
    expect(playback.playCalls, 1);
    expect(playback.isPlaying.value, isTrue);
  });
}
