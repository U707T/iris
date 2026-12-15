import 'dart:ui';

import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_player_ui_store.dart';
import 'package:iris/utils/logger.dart';
import 'package:iris/utils/platform.dart';
import 'package:window_manager/window_manager.dart';
import 'package:window_size/window_size.dart' as window_size;

/// 记忆里的窗口位置 / 大小（未开启记忆或数据不完整时返回 null）。
Rect? windowBoundsFromState(List<double>? bounds) {
  if (bounds == null || bounds.length != 4 ||
      !bounds.every((n) => n.isFinite) || bounds[2] <= 0 || bounds[3] <= 0) {
    return null;
  }
  return Rect.fromLTWH(bounds[0], bounds[1], bounds[2], bounds[3]);
}

/// 这块矩形是否还落在某块屏幕的可见区域里。
///
/// 外接屏被拔掉 / 分辨率变了之后直接 `setBounds` 会把窗口放到屏幕外，
/// 用户只会看到"应用启动了但找不到窗口"。
///
/// 单位：记忆里的 bounds 是**逻辑像素**（`window_manager` 口径），而
/// `screen.visibleFrame` 是**物理像素**（`window_size` 口径）。高 DPI 下不换算
/// 会误判（150% 时把逻辑 1200 宽当成物理 1200，实际只占 800 逻辑宽），
/// 于是把本来可见的窗口判成屏外、或者反过来。
Future<bool> isVisibleOnScreen(Rect rect) async {
  try {
    final screens = await window_size.getScreenList();
    if (screens.isEmpty) return true;
    return screens.any((screen) {
      final logicalFrame = _toLogicalFrame(
        screen.visibleFrame,
        screen.scaleFactor,
      );
      return isWindowVisibleInFrame(rect, logicalFrame);
    });
  } catch (_) {
    return true;
  }
}

const double kWindowTitleBarHeight = 48;

/// 窗口矩形与屏幕可见区的交集里，必须看得到顶部标题栏带；否则用户既
/// 看不到关闭 / 最大化按钮，也没有拖动区可以救回窗口。
bool isWindowVisibleInFrame(Rect window, Rect frame) {
  if (window.width <= 100 || window.height <= 0) return false;
  final topBandHeight = window.height < kWindowTitleBarHeight
      ? window.height
      : kWindowTitleBarHeight;
  final topBand = Rect.fromLTWH(
    window.left,
    window.top,
    window.width,
    topBandHeight,
  );
  final intersect = frame.intersect(topBand);
  return intersect.width > 100 && intersect.height >= topBandHeight - 1;
}

/// 物理像素矩形 → 逻辑像素矩形；`scaleFactor <= 0` 时原样返回。
Rect _toLogicalFrame(Rect physical, double scaleFactor) {
  if (scaleFactor <= 0 || scaleFactor == 1) return physical;
  return Rect.fromLTWH(
    physical.left / scaleFactor,
    physical.top / scaleFactor,
    physical.width / scaleFactor,
    physical.height / scaleFactor,
  );
}

bool _restoredBounds = false;
bool _restoredMaximize = false;

/// 把记忆里的窗口状态应用到当前窗口。**幂等**：
///
/// - `main()` 在 `show()` 之前先调一次（窗口还没显示，不会看到跳动）；
/// - `useRememberWindow` 首帧后再调一次兜底（隐藏时 `setBounds` 被平台忽略时
///   还能补上）。已经成功应用过的步骤直接跳过，所以不会出现"先跳一下再跳回来"。
///
/// 全屏 / 画中画的临时形态不写进记忆，见 [saveCurrentWindowState]。
Future<void> applySavedWindowState() async {
  if (!isDesktop) return;

  final appStore = useAppStore();
  if (!appStore.state.rememberWindowSize) {
    _restoredBounds = true;
    _restoredMaximize = true;
    return;
  }

  if (!_restoredBounds) {
    final rect = windowBoundsFromState(appStore.state.windowBounds);
    try {
      if (rect != null && await isVisibleOnScreen(rect)) {
        await windowManager.setBounds(rect);
      } else if (rect != null) {
        await windowManager.center();
      }
      _restoredBounds = true;
    } catch (e) {
      // 保持 false: 交给 useRememberWindow 的首帧兜底再试一次
      logger('Error restoring window bounds: $e');
    }
  }

  if (!_restoredMaximize) {
    try {
      if (appStore.state.windowMaximized) await windowManager.maximize();
      _restoredMaximize = true;
    } catch (e) {
      logger('Error restoring maximized window: $e');
    }
  }
}

/// 立即保存当前窗口位置 / 大小 / 最大化状态。
///
/// 平时由 useRememberWindow 的 600ms 防抖调用；关窗时也要显式 flush 一次，
/// 否则「拖完窗口立刻 Alt+F4」会丢掉最后一次调整。
/// 全屏时不覆盖普通窗口的 bounds，和防抖保存的行为保持一致。
///
/// 画中画小窗是临时的显示形态，**不写进普通窗口记忆**：把 420dp 的尺寸记成
/// 「上次的窗口大小」，下次启动就会以一块小窗开场（而且用户已经关掉画中画也
/// 回不去）。小窗自己的位置 / 尺寸由 [saveCurrentPictureInPictureBounds]
/// 记在 [AppState.pipBounds] 里。
Future<void> saveCurrentWindowState() async {
  if (!isDesktop) return;
  if (usePlayerUiStore().state.isPictureInPicture) {
    await saveCurrentPictureInPictureBounds();
    return;
  }
  if (!useAppStore().state.rememberWindowSize) return;

  try {
    if (await windowManager.isFullScreen() || await windowManager.isMinimized()) return;

    final bool maximized = await windowManager.isMaximized();

    if (maximized) {
      await useAppStore().updateWindowBounds(
        useAppStore().state.windowBounds,
        maximized: true,
      );
      return;
    }

    final bounds = await windowManager.getBounds();
    await useAppStore().updateWindowBounds(
      [bounds.left, bounds.top, bounds.width, bounds.height],
      maximized: false,
    );
  } catch (e) {
    logger('Error saving window state: $e');
  }
}

/// 立即保存画中画小窗的位置 / 尺寸（只在小窗状态里生效）。
///
/// 与普通窗口记忆分开存（`AppState.pipBounds`），所以「退出小窗后主窗口变成
/// 420dp」和「下次启动以小窗尺寸开场」都不会发生；开关沿用「记住窗口大小」
/// 这个用户偏好，关掉记忆时小窗也不记忆。
Future<void> saveCurrentPictureInPictureBounds() async {
  if (!isDesktop) return;
  if (!useAppStore().state.rememberWindowSize) return;
  if (!usePlayerUiStore().state.isPictureInPicture) return;

  try {
    final bounds = await windowManager.getBounds();
    await useAppStore().updatePipBounds([
      bounds.left,
      bounds.top,
      bounds.width,
      bounds.height,
    ]);
  } catch (e) {
    logger('Error saving picture-in-picture bounds: $e');
  }
}
