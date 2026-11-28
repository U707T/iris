import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_zustand/flutter_zustand.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/utils/logger.dart';
import 'package:iris/utils/platform.dart';
import 'package:iris/utils/window_state.dart';
import 'package:window_manager/window_manager.dart';

/// 窗口大小/位置/最大化状态记忆。
///
/// 应用窗口状态分两步：
/// 1. `main()` 在 `show()` 之前就用记忆里的尺寸建窗（见 [applySavedWindowState]），
///    所以启动时不会先闪一下 1280x720 再跳过去；
/// 2. 这里在首帧后兜底再应用一次（隐藏窗口上 `setBounds` 可能被平台忽略），
///    并在窗口被移动 / 缩放 / 最大化时延迟保存，避免频繁写盘。
///
/// 恢复逻辑与保存逻辑都在 `utils/window_state.dart`，两处不会各算一套。
void useRememberWindow() {
  final context = useContext();

  final rememberWindowSize =
      useAppStore().select(context, (state) => state.rememberWindowSize);

  final saveTimer = useRef<Timer?>(null);
  final isRestoring = useRef(true);
  final listener = useMemoized(() => _WindowStateListener(), []);

  Future<void> saveWindowState() async {
    if (!isDesktop || !rememberWindowSize) return;
    if (isRestoring.value) return;
    // 与关窗前的 flush 共用同一份保存逻辑
    await saveCurrentWindowState();
  }

  void scheduleSave() {
    if (!isDesktop || !rememberWindowSize) return;
    saveTimer.value?.cancel();
    saveTimer.value =
        Timer(const Duration(milliseconds: 600), saveWindowState);
  }

  useEffect(() {
    if (!isDesktop) return null;

    Future<void> restore() async {
      final appStore = useAppStore();

      if (!rememberWindowSize) {
        isRestoring.value = false;
        return;
      }

      // bootstrap 已经等过 store; 这里只兜底插件异常 / 极慢的磁盘。
      try {
        await appStore.ready.timeout(const Duration(seconds: 3));
      } catch (e) {
        logger('Waiting for AppStore before window restore failed: $e');
      }
      if (!appStore.isLoaded) {
        isRestoring.value = false;
        return;
      }

      try {
        await applySavedWindowState();
      } finally {
        isRestoring.value = false;
      }
    }

    listener.onChange = scheduleSave;
    windowManager.addListener(listener);

    // 等首帧布局完成后再兜底应用一次（main 已经在 show 之前试过了）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(milliseconds: 50), restore);
    });

    return () {
      windowManager.removeListener(listener);
      saveTimer.value?.cancel();
    };
  }, [rememberWindowSize]);
}

class _WindowStateListener extends WindowListener {
  void Function()? onChange;

  @override
  void onWindowResize() => onChange?.call();

  @override
  void onWindowResized() => onChange?.call();

  @override
  void onWindowMove() => onChange?.call();

  @override
  void onWindowMoved() => onChange?.call();

  @override
  void onWindowMaximize() => onChange?.call();

  @override
  void onWindowUnmaximize() => onChange?.call();
}
