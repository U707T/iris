import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_zustand/flutter_zustand.dart';
import 'package:iris/hooks/player/use_player_engine.dart';
import 'package:iris/hooks/use_app_lifecycle.dart';
import 'package:iris/models/player.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_play_queue_store.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

/// 「无帧进后台」的回归：暂停 / 保存 / 续播全部由生命周期回调直接驱动。
///
/// 旧实现把这段逻辑写在 `useAppLifecycleState()` 触发的 build effect 里。
/// hidden / paused 期间 Flutter 会停帧（测试里 `framesEnabled == false`），
/// 重建不会发生，于是：后台不保存进度、不记暂停意图；后台才完成的 open 仍
/// 会出声；回前台也不续播。这里不 pump 帧，只派发生命周期事件来验证。
///
/// 平台注入（`debugIsAndroidOverride`）只是为了在桌面宿主上验证 Android 分支；
/// 真实 libmpv / Android 生命周期仍要真机验收。
class _FakePlayback {
  _FakePlayback({bool playing = true}) : isPlaying = ValueNotifier(playing);

  final ValueNotifier<bool> isPlaying;
  int playCalls = 0;
  int pauseCalls = 0;
  int saveProgressCalls = 0;

  MediaPlayer buildPlayer() => MediaPlayer(
    isInitializing: false,
    isPlaying: isPlaying.value,
    position: Duration.zero,
    duration: const Duration(minutes: 1),
    buffer: Duration.zero,
    width: 1920,
    height: 1080,
    saveProgress: () async {
      saveProgressCalls++;
    },
    play: () async {
      playCalls++;
      // 与真实播放器一样异步回报播放状态。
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
  const _Harness({required this.androidOverride});

  final bool? androidOverride;

  @override
  Widget build(BuildContext context) {
    useAppLifecycle(debugIsAndroidOverride: androidOverride);
    return const SizedBox.shrink();
  }
}

class _PlaybackHost extends StatelessWidget {
  const _PlaybackHost(this.playback, this.androidOverride);

  final _FakePlayback playback;
  final bool? androidOverride;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: playback.isPlaying,
      builder: (context, _, _) => Provider<MediaPlayer>.value(
        value: playback.buildPlayer(),
        child: _Harness(androidOverride: androidOverride),
      ),
    );
  }
}

void main() {
  late Directory supportDir;

  setUpAll(() async {
    supportDir = await Directory.systemTemp.createTemp('iris_app_lifecycle');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => supportDir.path,
        );
    await useAppStore().ready;
    await usePlayQueueStore().ready.timeout(
      const Duration(seconds: 5),
      onTimeout: () {},
    );
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    // Windows 上 store 可能还持有状态文件句柄, 删不掉就留给系统临时目录。
    try {
      if (await supportDir.exists()) await supportDir.delete(recursive: true);
    } on FileSystemException {
      // ignore: 测试临时目录清理失败不影响结论
    }
  });

  // 一个 testWidgets 内跑完所有场景：flutter_zustand 销毁 store 是异步的，
  // 每个用例单独重建 root 会让下一个用例碰到正在关闭的 store。
  testWidgets('无帧进后台: 保存进度、记录暂停意图、回前台只续播后台暂停的内容', (tester) async {
    int scenario = 0;

    Future<_FakePlayback> mount({
      bool playing = true,
      bool? android = true,
    }) async {
      final playback = _FakePlayback(playing: playing);
      await tester.pumpWidget(
        StoreScope(
          child: MaterialApp(
            home: KeyedSubtree(
              key: ValueKey(scenario++),
              child: _PlaybackHost(playback, android),
            ),
          ),
        ),
      );
      await tester.pump();
      return playback;
    }

    Future<void> lifecycle(AppLifecycleState state) async {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.idle();
    }

    // 1. Android 播放中进后台：无帧下暂停 + 记暂停意图 + 保存进度，回前台续播。
    var playback = await mount(android: true);
    await lifecycle(AppLifecycleState.resumed);

    await lifecycle(AppLifecycleState.inactive);
    expect(playback.pauseCalls, 0, reason: '通知栏 / 权限弹窗只是 inactive, 不该暂停');
    expect(playback.saveProgressCalls, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    // 从这里开始没有帧: 旧实现靠 build 里的 effect 驱动, 这段逻辑完全不会跑。
    expect(tester.binding.framesEnabled, isFalse);
    await tester.idle();
    expect(playback.saveProgressCalls, 1, reason: '无帧也必须落盘进度');
    expect(playback.pauseCalls, 0, reason: 'hidden 还不是真正的后台');

    await lifecycle(AppLifecycleState.paused);
    expect(tester.binding.framesEnabled, isFalse);
    expect(playback.saveProgressCalls, 2);
    expect(playback.pauseCalls, 1, reason: '无帧也要暂停');
    expect(BackgroundPlaybackState.isHeldInBackground, isTrue);
    expect(BackgroundPlaybackState.pausedByBackground, isTrue);

    await lifecycle(AppLifecycleState.inactive);
    expect(
      BackgroundPlaybackState.pausedByBackground,
      isTrue,
      reason: '还没回到前台, 不能提前续播',
    );
    expect(playback.playCalls, 0);

    await lifecycle(AppLifecycleState.resumed);
    expect(playback.playCalls, 1, reason: '被后台暂停的内容回前台续播');
    expect(BackgroundPlaybackState.pausedByBackground, isFalse);
    expect(BackgroundPlaybackState.isHeldInBackground, isFalse);

    // 2. 用户自己暂停的内容：进后台不记暂停意图，回前台也不续播。
    playback = await mount(playing: false);
    await lifecycle(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.idle();
    await lifecycle(AppLifecycleState.paused);
    expect(playback.pauseCalls, 0);
    expect(playback.saveProgressCalls, greaterThanOrEqualTo(1));
    expect(BackgroundPlaybackState.pausedByBackground, isFalse);
    await lifecycle(AppLifecycleState.inactive);
    await lifecycle(AppLifecycleState.resumed);
    expect(playback.playCalls, 0, reason: '用户自己暂停的不算后台暂停');

    // 3. 后台才装载完成：引擎看到 hold 标记不自动播放并记下"因后台暂停"，回前台续播。
    playback = await mount(playing: false);
    await lifecycle(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.idle();
    await lifecycle(AppLifecycleState.paused);
    expect(BackgroundPlaybackState.isHeldInBackground, isTrue);
    // use_player_engine 的 shouldPlay 在后台抑制这次自动播放时写的就是这一句。
    BackgroundPlaybackState.setPausedByBackground(true);
    await lifecycle(AppLifecycleState.inactive);
    await lifecycle(AppLifecycleState.resumed);
    expect(playback.playCalls, 1, reason: '后台才装载完的内容回前台续播');

    // 4. 非 Android 宿主：只保存进度，不暂停 / 不续播（桌面由失焦暂停负责）。
    playback = await mount(android: false);
    await lifecycle(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.idle();
    await lifecycle(AppLifecycleState.paused);
    expect(playback.saveProgressCalls, greaterThanOrEqualTo(1));
    expect(playback.pauseCalls, 0);
    expect(BackgroundPlaybackState.isHeldInBackground, isFalse);
    await lifecycle(AppLifecycleState.inactive);
    await lifecycle(AppLifecycleState.resumed);
    expect(playback.playCalls, 0);

    // 5. 卸载播放页后状态清空：不能把"欠一次续播"留给下一次挂载。
    BackgroundPlaybackState.setPausedByBackground(true);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.idle();
    expect(BackgroundPlaybackState.isHeldInBackground, isFalse);
    expect(BackgroundPlaybackState.pausedByBackground, isFalse);
  });
}
