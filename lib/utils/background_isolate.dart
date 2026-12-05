import 'dart:async';
import 'dart:isolate';

import 'package:iris/utils/logger.dart';

/// 在后台 isolate 里执行 [computation], 超时后放弃并返回 `null`。
///
/// 启动路径上有几类**同步阻塞**调用: Windows 上对每个盘符查卷信息
/// (`GetVolumeInformation` / `GetDiskFreeSpaceEx`)、同步目录列举、网络快捷
/// 方式的 COM 解析。存在已映射但当前不可达的网络盘时, 这些 Win32 调用要等
/// 网络重定向器超时 (常见 20–60 秒/盘) 才返回, 直接占住 Flutter UI isolate,
/// 窗口连首帧都画不出来 (见 README 的启动阻塞问题)。
///
/// 把这类工作搬到后台 isolate 只解决"UI 不卡"; 后台任务本身仍要等系统超时,
/// 因此这里再加一个超时: 到点后调用方走降级路径 (空列表 / 单文件队列),
/// 而 isolate 用 [Isolate.kill] 直接杀掉 —— `Isolate.run` 没有取消入口,
/// 超时后它会继续占着线程等一次可能几分钟的 syscall 返回。
Future<T?> runInBackground<T>(
  FutureOr<T> Function() computation, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final result = ReceivePort();
  Isolate? isolate;
  try {
    isolate = await Isolate.spawn<_BackgroundRequest>(
      _backgroundEntry,
      _BackgroundRequest(computation, result.sendPort),
    );
    final Object? message = await result.first.timeout(timeout);
    if (message is _BackgroundSuccess) return message.value as T;
    if (message is _BackgroundFailure) {
      logger('Background computation failed: ${message.error}');
    }
    return null;
  } on TimeoutException {
    logger('Background computation timed out after ${timeout.inSeconds}s');
    return null;
  } catch (e) {
    logger('Background computation could not run: $e');
    return null;
  } finally {
    result.close();
    isolate?.kill(priority: Isolate.immediate);
  }
}

void _backgroundEntry(_BackgroundRequest request) async {
  try {
    final value = await request.computation();
    request.sendPort.send(_BackgroundSuccess(value));
  } catch (e) {
    request.sendPort.send(_BackgroundFailure('$e'));
  }
}

class _BackgroundRequest {
  _BackgroundRequest(this.computation, this.sendPort);

  final FutureOr<Object?> Function() computation;
  final SendPort sendPort;
}

class _BackgroundSuccess {
  _BackgroundSuccess(this.value);

  final Object? value;
}

class _BackgroundFailure {
  _BackgroundFailure(this.error);

  final String error;
}
