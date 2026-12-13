import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_zustand/flutter_zustand.dart';
import 'package:iris/l10n/app_localizations.dart';
import 'package:iris/models/file.dart';
import 'package:iris/models/player.dart';
import 'package:iris/models/store/play_queue_state.dart';
import 'package:iris/pages/player/control_bar/control_bar.dart';
import 'package:iris/pages/player/gesture/player_gesture_layer.dart';
import 'package:iris/pages/player/gesture/seek_hub.dart';
import 'package:iris/pages/player/overlays/gesture_overlay.dart';
import 'package:iris/pages/player/short_video/short_video_feed_widgets.dart';
import 'package:iris/pages/player/short_video/short_video_view.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_play_queue_store.dart';
import 'package:iris/store/use_player_ui_store.dart';
import 'package:iris/utils/platform.dart';
import 'package:iris/utils/volume_steps.dart';
import 'package:provider/provider.dart';

/// PC 端的输入回归。
///
/// 短视频模式里曾经所有按钮都点不动：按钮在手势层**里面**，而
/// `PlayerTapGestureRecognizer` 在抬起时抢跑 `resolve(accepted)`，
/// 竞技场还没结算就把胜利拿走了 —— 于是「点退出」变成「播放 / 暂停」，
/// 短视频模式在 PC 上退不出去（安卓还有系统返回键兜底，所以只有 PC 中招）。
///
/// 这里钉住修复后的两条不变量：
/// 1. 深层控件（按钮 / 进度条）优先拿到点击；
/// 2. 点画面本身仍然一切照旧（单击播放暂停、双击快进、拖动翻页）。
///
/// 注：`flutter_zustand` 的 `StoreScope` 一卸载就会 dispose 掉整个
/// StoreLocator，同一文件里第二个用例拿不到可用的 store —— 所以依赖 store
/// 的场景集中在一个 `testWidgets` 里（仓库里其它 widget 测试也是这个前提）。
MediaPlayer _dummyPlayer({void Function()? onPlay, void Function()? onSeek}) =>
    MediaPlayer(
      isInitializing: false,
      isPlaying: false,
      position: Duration.zero,
      duration: const Duration(seconds: 30),
      buffer: Duration.zero,
      width: 1920,
      height: 1080,
      saveProgress: () async {},
      play: () async => onPlay?.call(),
      pause: () async {},
      backward: (_) async {},
      forward: (_) async {},
      stepBackward: () async {},
      stepForward: () async {},
      seek: (_) async => onSeek?.call(),
      screenshot: () async => null,
      getStats: () => const {},
    );

Widget _app(Widget child, MediaPlayer player) => StoreScope(
  child: Provider<MediaPlayer>.value(
    value: player,
    child: MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Future.wait([useAppStore().ready, usePlayQueueStore().ready]);
  });

  test('滚轮步进: 一格滚轮约 4%, 触控板细滚要攒够才走一格', () {
    final stepper = VolumeWheelStepper();
    // 向上滚 (dy < 0) = 调大
    expect(stepper.stepFor(-100), 4);
    // 向下滚 = 调小
    expect(stepper.stepFor(120), -4);
    // 触控板: 一次只有几像素, 攒够 25 之前不动
    expect(stepper.stepFor(-5), 0);
    expect(stepper.stepFor(-5), 0);
    expect(stepper.stepFor(-15), 1);
    // 换向不把上一次的余量抵掉: 重新从本次的正向开始攒
    expect(stepper.stepFor(-20), 0);
    expect(stepper.stepFor(10), 0);
    expect(stepper.stepFor(15), -1);
    // 巨大的合成事件有上限
    expect(stepper.stepFor(-4000), 10);
    expect(kDesktopVolumeKeyStep, 5);
    expect(kFineVolumeKeyStep, 1);
  });

  testWidgets('桌面滚轮: 不按 Ctrl 交音量, 按 Ctrl 仍然是缩放', (tester) async {
    debugIsDesktopOverride = true;
    addTearDown(() => debugIsDesktopOverride = null);

    final scrolls = <double>[];
    final zooms = <double>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerGestureLayer(
            readPlayer: () => _dummyPlayer(),
            seekStepSeconds: () => 5,
            onTap: () {},
            onDoubleTapMiddle: () {},
            onLongPressStart: () {},
            onLongPressEnd: () {},
            readZoom: () => 1.0,
            onZoom: zooms.add,
            onZoomIndicator: (_) {},
            onVolumeWheel: scrolls.add,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );

    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: Offset(200, 300),
        scrollDelta: Offset(0, -100),
      ),
    );
    await tester.pump();
    expect(scrolls, [-100], reason: '向上滚 = 调大音量');
    expect(zooms, isEmpty);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: Offset(200, 300),
        scrollDelta: Offset(0, -100),
      ),
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(scrolls, [-100], reason: 'Ctrl + 滚轮不改音量');
    expect(zooms, hasLength(1), reason: 'Ctrl + 滚轮仍然是缩放');
  });

  testWidgets('PC: 短视频按钮 / 进度条 / 翻页与控制栏音量入口', (tester) async {
    debugIsDesktopOverride = true;
    addTearDown(() => debugIsDesktopOverride = null);

    usePlayQueueStore().set(
      PlayQueueState(
        playQueue: [
          for (var i = 0; i < 3; i++)
            PlayQueueItem(
              file: FileItem(
                name: '$i.mp4',
                uri: '$i.mp4',
                type: ContentType.video,
              ),
              index: i,
            ),
        ],
        currentIndex: 0,
      ),
    );
    await tester.binding.setSurfaceSize(const Size(400, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    // ---- 短视频模式 ----
    var plays = 0;
    var seeks = 0;
    Future<void> pumpShortVideo() async {
      usePlayerUiStore().updateShortVideoMode(true);
      await tester.pumpWidget(
        _app(
          const SizedBox.expand(child: ShortVideoView()),
          _dummyPlayer(onPlay: () => plays++, onSeek: () => seeks++),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }

    await pumpShortVideo();

    // 1) 点退出按钮: 退出, 且没有被当成"点画面"
    plays = 0;
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      usePlayerUiStore().state.isShortVideoMode,
      isFalse,
      reason: '退出按钮必须真的退出（PC 没有系统返回键）',
    );
    expect(plays, 0, reason: '点按钮不该被手势层当成"点画面"');

    // 2) 点进度条中段: 是 seek, 不是播放暂停
    await pumpShortVideo();
    plays = 0;
    seeks = 0;
    final barRect = tester.getRect(find.byType(ShortVideoFeedProgressBar));
    await tester.tapAt(Offset(barRect.center.dx, barRect.center.dy));
    await tester.pump(const Duration(milliseconds: 400));
    expect(seeks, greaterThan(0), reason: '点进度条要 seek');
    expect(plays, 0, reason: '点进度条不该切播放');

    // 3) 点画面本身仍然是播放 / 暂停
    plays = 0;
    await tester.tapAt(const Offset(200, 300));
    await tester.pump(const Duration(milliseconds: 400));
    expect(plays, 1, reason: '画面上的单击仍然切播放');

    // 4) 双击左侧: 快退一次, 待确认的单击被撤销
    plays = 0;
    seeks = 0;
    await tester.tapAt(const Offset(60, 300));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(const Offset(60, 300));
    await tester.pump(const Duration(milliseconds: 400));
    expect(seeks, 1, reason: '双击应该 seek 一次');
    expect(plays, 0, reason: '双击不能顺带播放 / 暂停');

    // 5) 右键点画面: 不切播放
    plays = 0;
    final right = await tester.startGesture(
      const Offset(200, 300),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await right.up();
    await tester.pump(const Duration(milliseconds: 400));
    expect(plays, 0, reason: '右键不该被当成单击');

    // 6) 鼠标上下拖动不再翻页（PC 上纵向拖一格就换片太容易误触）
    final drag = await tester.startGesture(
      const Offset(200, 450),
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(0, -35));
      await tester.pump(const Duration(milliseconds: 32));
    }
    await drag.up();
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(
      usePlayQueueStore().state.currentIndex,
      0,
      reason: '桌面端的鼠标拖动不该再交给 PageView 翻页',
    );

    // 6b) 触屏 / 触控板的上下滑动仍然翻页
    final swipe = await tester.startGesture(
      const Offset(200, 450),
      kind: PointerDeviceKind.touch,
    );
    for (var i = 0; i < 10; i++) {
      await swipe.moveBy(const Offset(0, -35));
      await tester.pump(const Duration(milliseconds: 32));
    }
    await swipe.up();
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(
      usePlayQueueStore().state.currentIndex,
      1,
      reason: '触屏 / 触控板的纵向滑动仍然翻页',
    );

    // ---- 桌面滚轮真的改到应用音量（手势层 -> store -> 指示条） ----
    seekHub.reset();
    await useAppStore().updateVolume(80, persist: false);
    await tester.pumpWidget(
      _app(
        SizedBox.expand(
          child: GestureOverlay(
            showControl: () {},
            hideControl: () {},
            showProgress: () {},
          ),
        ),
        _dummyPlayer(),
      ),
    );
    await tester.pump();

    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: Offset(200, 300),
        scrollDelta: Offset(0, -100),
      ),
    );
    await tester.pump();
    expect(
      useAppStore().state.volume,
      84,
      reason: '向上滚一格 100px = +4%',
    );
    expect(find.byIcon(Icons.volume_up_rounded), findsOneWidget, reason: '中央指示条');

    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: Offset(200, 300),
        scrollDelta: Offset(0, 100),
      ),
    );
    await tester.pump();
    expect(useAppStore().state.volume, 80, reason: '向下滚一格 = -4%');

    // ---- 控制栏 ----
    usePlayerUiStore().updateShortVideoMode(false);
    Future<void> pumpBar() async {
      await tester.pumpWidget(
        _app(
          SizedBox(
            width: 900,
            height: 220,
            child: ControlBar(
              showControl: () {},
              showControlForHover: (callback) async => await callback,
            ),
          ),
          _dummyPlayer(),
        ),
      );
      await tester.pump();
    }

    await pumpBar();
    expect(
      find.byIcon(Icons.volume_up_rounded),
      findsOneWidget,
      reason: 'PC 两行布局必须有音量入口（没有内联滑条，也没有硬件音量键）',
    );

    debugIsDesktopOverride = false;
    await pumpBar();
    expect(
      find.byIcon(Icons.volume_up_rounded),
      findsNothing,
      reason: '安卓的两行布局保持五个位置，音量仍然只在「更多」里',
    );
  });
}
