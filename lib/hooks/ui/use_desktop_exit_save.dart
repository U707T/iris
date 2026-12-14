import 'dart:async';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:iris/pages/player/player_handoff.dart';
import 'package:iris/store/persistent_store.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_history_store.dart';
import 'package:iris/store/use_play_queue_store.dart';
import 'package:iris/store/use_storage_store.dart';
import 'package:iris/utils/logger.dart';
import 'package:iris/utils/platform.dart';
import 'package:iris/utils/window_state.dart';
import 'package:window_manager/window_manager.dart';

/// 桌面端关窗: 先保存播放进度, 再真正销毁窗口。
///
/// Windows / Linux / macOS 的 Alt+F4、任务栏关闭、系统关机不会经过
/// `AppLifecycleState.paused`（那是移动端的信号），所以
/// `useAppLifecycle` 里的保存不会触发。这里拦截 WM_CLOSE:
/// `setPreventClose(true)` 之下窗口不会自己关闭, 必须由监听器调用
/// `destroy()`，否则窗口关不掉。
///
/// 监听器挂在 Home 上（不随普通/短视频模式切换卸载），播放器取
/// [activeHandoffPlayer]（当前宿主注册的实例），两种模式都能保存。
void useDesktopExitSave() {
  useEffect(() {
    if (!isDesktop) return null;

    final listener = _WindowCloseListener(() async {
      try {
        final failures = <String>[];
        try {
          await activeHandoffPlayer?.saveProgress();
        } catch (e) {
          failures.add('播放进度: $e');
        }
        // 防抖保存可能还没触发: 关窗前把最后的位置 / 最大化状态补上
        await saveCurrentWindowState();
        // dispose() 会启动异步 save，但关窗前必须确认四个 JSON store 的队列已排空。
        // 不再用 try/catch 吞掉单个 store 错误：先逐个收集，保证其余 store 也 flush，
        // 然后把失败反馈到 UI，再销毁窗口。
        final List<PersistentStore<dynamic>> stores = [
          useAppStore(),
          useHistoryStore(),
          usePlayQueueStore(),
          useStorageStore(),
        ];
        for (final store in stores) {
          try {
            await store.flush();
          } catch (e) {
            failures.add('${store.runtimeType}: $e');
          }
        }
        if (failures.isNotEmpty) {
          throw StateError('本地状态未能全部保存：${failures.join('；')}');
        }
      } catch (e) {
        logger('Save progress before exit failed: $e');
        // 桌面端已进入退出路径，至少用日志 + 原生窗口标题提示一次，
        // 不阻塞退出；常驻 Banner 会在下次启动看到坏档/写失败状态时再提示。
        try {
          await windowManager.setTitle('IRIS · 保存失败（详情见日志）');
          await Future<void>.delayed(const Duration(seconds: 2));
        } catch (_) {}
      } finally {
        // 无论保存成功与否都必须销毁, 否则 setPreventClose 会把窗口卡住
        await windowManager.destroy();
      }
    });

    // macOS / Linux / Windows 都实现了 preventClose; 万一平台调用失败,
    // 退回"正常关窗"也比留下一个关不掉的窗口好。
    unawaited(windowManager.setPreventClose(true).catchError((Object e) {
      logger('setPreventClose failed: $e');
    }));
    windowManager.addListener(listener);

    return () {
      windowManager.removeListener(listener);
    };
  }, const []);
}

class _WindowCloseListener extends WindowListener {
  _WindowCloseListener(this.onClose);

  final Future<void> Function() onClose;

  /// WM_CLOSE 可能重复到达 (用户连点), 只处理第一次
  bool _handled = false;

  @override
  void onWindowClose() {
    if (_handled) return;
    _handled = true;
    unawaited(onClose());
  }
}
