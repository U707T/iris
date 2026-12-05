import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris/widgets/popup.dart';
import 'package:material_ui/material_ui.dart';

class _CountingPopup extends Popup<void> {
  _CountingPopup({
    required super.direction,
    required super.child,
    required this.onBuild,
  });

  final VoidCallback onBuild;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    onBuild();
    return super.buildPage(context, animation, secondaryAnimation);
  }
}

class _PopupList extends HookWidget {
  const _PopupList({required this.onLoad});

  final VoidCallback onLoad;

  @override
  Widget build(BuildContext context) {
    // 和存储面板一样，目录读取与滚动位置属于面板实例的状态。
    final load = useMemoized(() async {
      onLoad();
      return List.generate(100, (index) => 'File $index');
    }, const []);
    final files = useFuture(load).data ?? const <String>[];
    final controller = useScrollController();
    return ListView.builder(
      controller: controller,
      itemExtent: 48,
      itemCount: files.length,
      itemBuilder: (_, index) => Text(files[index]),
    );
  }
}

void main() {
  for (final direction in PopupDirection.values) {
    testWidgets(
      '${direction.name} popup retains loaded list and scroll on app rebuilds',
      (tester) async {
        final navigator = GlobalKey<NavigatorState>();
        final revision = ValueNotifier(0);
        var loads = 0;
        var pageBuilds = 0;
        await tester.pumpWidget(
          ValueListenableBuilder<int>(
            valueListenable: revision,
            builder: (_, value, _) => MaterialApp(
              navigatorKey: navigator,
              // MaterialApp 更新会通知现存 Route 重建，和健康轮询触发的重建一致。
              theme: ThemeData(
                useMaterial3: true,
                scaffoldBackgroundColor: value.isEven
                    ? Colors.white
                    : Colors.grey,
              ),
              home: const Scaffold(body: Text('Home')),
            ),
          ),
        );
        var popupDidDismiss = false;
        navigator.currentState!
            .push<void>(
              _CountingPopup(
                direction: direction,
                onBuild: () => pageBuilds++,
                child: _PopupList(onLoad: () => loads++),
              ),
            )
            .then((_) => popupDidDismiss = true);
        await tester.pumpAndSettle();
        expect(loads, 1);

        await tester.drag(find.byType(ListView), const Offset(0, -600));
        await tester.pumpAndSettle();
        final scrollable = tester.state<ScrollableState>(
          find.byType(Scrollable),
        );
        final offset = scrollable.position.pixels;
        expect(offset, greaterThan(0));

        for (var i = 0; i < 3; i++) {
          final previousPageBuilds = pageBuilds;
          revision.value++;
          await tester.pumpAndSettle();
          expect(
            pageBuilds,
            greaterThan(previousPageBuilds),
            reason: '确认本轮确实重建了 Popup 页面',
          );
          expect(loads, 1, reason: '外层重建不得重读列表');
          expect(
            tester.state<ScrollableState>(find.byType(Scrollable)),
            same(scrollable),
          );
          expect(scrollable.position.pixels, offset);
        }

        // 横竖屏 / 分屏尺寸变化也会重建路由，但不应触发再次扫描。
        addTearDown(tester.view.resetPhysicalSize);
        tester.view.physicalSize = const Size(500, 700);
        await tester.pumpAndSettle();
        expect(loads, 1);
        expect(
          tester.state<ScrollableState>(find.byType(Scrollable)),
          same(scrollable),
        );
        expect(scrollable.position.pixels, offset);

        // 未越过阈值的小幅拖动应回弹，不能误关弹层。
        await tester.drag(
          find.byType(Dismissible),
          Offset(direction == PopupDirection.left ? -30 : 30, 0),
        );
        await tester.pumpAndSettle();
        expect(popupDidDismiss, isFalse);
        expect(find.byType(_PopupList), findsOneWidget);

        // 状态保持后仍可从左右两侧正常滑动关闭弹层。
        await tester.drag(
          find.byType(Dismissible),
          Offset(direction == PopupDirection.left ? -600 : 600, 0),
        );
        await tester.pumpAndSettle();
        expect(find.byType(_PopupList), findsNothing);
        expect(popupDidDismiss, isTrue);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        revision.dispose();
      },
    );
  }
}
