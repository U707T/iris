import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

/// Queue entries, including repeated files, each own a load lifetime.
void usePlaybackEntryEffect({
  required Object? file,
  required int entryIndex,
  required VoidCallback load,
  required VoidCallback stop,
  required VoidCallback invalidate,
}) {
  useEffect(() {
    var alive = true;
    // Keyed hooks initialize their replacement before disposing the old effect
    // at the end of build. Let that cleanup invalidate the old session first.
    scheduleMicrotask(() {
      if (!alive) return;
      if (file == null) {
        invalidate();
        stop();
      } else {
        load();
      }
    });
    return () {
      alive = false;
      invalidate();
    };
  }, [file, entryIndex]);
}

/// Owns one media load and its late backend errors. Native operations can finish
/// after cancellation; only the current generation may publish state or play.
class PlaybackLoadSession extends ChangeNotifier {
  int _generation = 0;
  bool _alive = true;
  StreamSubscription<String>? _errors;
  bool initializing = false;

  /// 装载期错误 (ready / open / 首帧 / play 失败): 致命, 重试需要整段重开。
  Object? loadError;

  /// 运行期错误 (后端 error 流): 可恢复, 不要求重新 open, 位置/进度仍然有效。
  String? runtimeError;

  bool get hasError => loadError != null || runtimeError != null;

  /// 清除运行期错误（「重试」续播时用）：保留已装载的媒体、位置与进度，
  /// 不 invalidate 当前代际。装载期错误仍按原路径整段重开。
  void clearRuntimeError() {
    if (runtimeError == null) return;
    runtimeError = null;
    notifyListeners();
  }

  /// 当前装载代际: 自动重试前用它确认"还是同一次装载、没有被换片作废"。
  int get generation => _generation;

  bool get isAlive => _alive;

  /// 兼容旧调用: 是否有错误 / 错误文本。
  String? get error => loadError?.toString() ?? runtimeError;

  /// Identity of the last successfully loaded entry; invalidation clears it.
  Object? loadedIdentity;

  void invalidate() {
    _generation++;
    final subscription = _errors;
    _errors = null;
    if (subscription != null) unawaited(subscription.cancel());
    initializing = false;
    loadError = null;
    runtimeError = null;
    loadedIdentity = null;
  }

  Future<void> load({
    Object? identity,
    required Stream<String> errors,
    required Future<void> Function() ready,
    required Future<void> Function() open,
    required Future<void> Function() firstFrame,
    required Future<void> Function() play,
    required bool Function() shouldPlay,
  }) async {
    if (!_alive) return;
    invalidate();
    final generation = _generation;
    bool current() => _alive && generation == _generation && !hasError;
    initializing = true;
    loadError = null;
    runtimeError = null;
    notifyListeners();
    try {
      await ready();
      if (!current()) return;
      _errors = errors.listen((message) {
        if (!current()) return;
        // 装载期间的后端错误也必须走装载重试。只在已就绪后保留媒体与进度。
        if (initializing) {
          loadError = message;
        } else {
          runtimeError = message;
        }
        initializing = false;
        notifyListeners();
      });
      if (!current()) return;
      await open();
      if (!current()) return;
      await firstFrame();
      if (!current()) return;
      if (shouldPlay()) await play();
    } catch (e) {
      if (current()) loadError = e;
    } finally {
      if (_alive && generation == _generation && initializing) {
        loadedIdentity = hasError ? null : identity;
        initializing = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _alive = false;
    invalidate();
    super.dispose();
  }
}
