import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:iris/pages/player/short_video/short_video_page_sync.dart';
import 'package:iris/utils/logger.dart';
import 'package:iris/utils/platform.dart';

/// A swipe changes playback only after PageView's own settling animation ends.
/// External navigation animates adjacent pages without feeding back.
class ShortVideoPager extends StatefulWidget {
  const ShortVideoPager({
    super.key,
    required this.currentIndex,
    required this.itemCount,
    required this.itemBuilder,
    required this.onPageSettled,
  });

  final int currentIndex;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final ValueChanged<int> onPageSettled;

  @override
  State<ShortVideoPager> createState() => _ShortVideoPagerState();
}

class _ShortVideoPagerState extends State<ShortVideoPager> {
  late final _controller = PageController(
    initialPage: widget.currentIndex,
    keepPage: false, // The queue owns the position, including on re-entry.
  );
  late final _sync = ShortVideoPageSync(_controller);
  bool _userScrolling = false;

  @override
  void didUpdateWidget(covariant ShortVideoPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.currentIndex != oldWidget.currentIndex ||
        widget.itemCount != oldWidget.itemCount) {
      _userScrolling = false;
      unawaited(
        _sync.syncTo(widget.currentIndex).catchError((Object error) {
          logger('Short video page sync failed: $error');
        }),
      );
    }
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification &&
        (notification.dragDetails != null || !_sync.isSyncing)) {
      // Implicit scrolling from accessibility or focus also changes the
      // visible page, but has no drag details.
      _userScrolling = true;
    }
    if (notification is ScrollEndNotification) {
      if (!_userScrolling || _sync.isSyncing) return false;
      final page = _controller.page;
      if (page == null) return false;
      final target = page.round();
      // Touching a moving page ends the ballistic activity as Flutter enters
      // a hold. Keep tracking until the drag or the resumed spring settles.
      if ((page - target).abs() >= 0.000001) return false;
      _userScrolling = false;
      if (target >= 0 &&
          target < widget.itemCount &&
          target != widget.currentIndex) {
        widget.onPageSettled(target);
      }
    }
    return false;
  }

  @override
  void dispose() {
    _sync.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(
          scrollbars: false,
          overscroll: false,
          // 桌面端不再接受鼠标按住拖动翻页：鼠标左右滑是「调进度」，纵向拖一格
          // 就翻页很容易误触，而滚轮 / ↑↓ / 媒体键已经够用。触屏、触控板与
          // 手写笔的滑动保留（手机本来只能滑）。
          dragDevices: {
            PointerDeviceKind.touch,
            PointerDeviceKind.stylus,
            PointerDeviceKind.trackpad,
            if (!isDesktop) PointerDeviceKind.mouse,
          },
        ),
        child: PageView.builder(
          controller: _controller,
          scrollDirection: Axis.vertical,
          // Mount adjacent video surfaces before they slide into view.
          allowImplicitScrolling: true,
          itemCount: widget.itemCount,
          itemBuilder: widget.itemBuilder,
        ),
      ),
    );
  }
}
