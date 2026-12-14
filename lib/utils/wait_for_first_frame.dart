import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:iris/utils/logger.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:media_kit_video/windows_video_size.dart';

VideoController createPlaybackController(Player player) {
  if (!Platform.isWindows) return VideoController(player);
  final software = Platform.environment['IRIS_SOFTWARE_VIDEO'] == '1';
  logger('Windows video output: software=$software');
  return VideoController(
    player,
    configuration: VideoControllerConfiguration(
      // Keep decoded frames independent of the ANGLE render device.
      hwdec: software ? 'no' : 'auto-copy',
      enableHardwareAcceleration: !software,
    ),
  );
}

/// 等待视频输出渲染出第一帧 (带超时兜底)。
///
/// 解决"开局先响声音、画面还黑着"的问题: 视频输出 (纹理 / 渲染表面) 与首帧
/// 解码通常比音频慢, 若这期间已经开始播放, 就会出现有声音没画面。
/// 用法: 以暂停方式 `open()` 之后、真正 `play()` 之前调用 —— 首帧就绪再出声,
/// 音画一起出现。
///
/// 注意:
/// - 只对**视频**调用 (音频永远等不到首帧), 且必须带超时兜底,
///   个别文件 / 平台上该信号可能不会到达, 不能让播放卡死;
/// - Android 上该信号实际是"视频参数就绪"(画面尺寸已知) 的事件,
///   比真正的首帧渲染更早, 因此等待成本很低。
Future<void> waitForFirstFrame(
  VideoController controller, {
  Duration timeout = const Duration(milliseconds: 800),
}) async {
  try {
    await waitForVideoOutput(
      firstFrame: controller.waitUntilFirstFrameRendered,
      current: () => controller.player.state.videoParams,
      changes: controller.player.stream.videoParams,
      texture: Platform.isWindows ? controller.rect : null,
      timeout: timeout,
    );
  } catch (e) {
    logger(
      'Wait for first frame failed '
      '(timeout ${timeout.inMilliseconds}ms): $e; '
      'video=${controller.player.state.width}x${controller.player.state.height}; '
      'texture=${controller.id.value}; rect=${controller.rect.value}',
    );
  }
}

/// media_kit 在 open 时重置媒体参数，但控制器的首帧信号只完成一次。
/// 复用播放器时还要等当前媒体的有效尺寸。两者共用同一个超时预算。
Future<void> waitForVideoOutput({
  required Future<void> firstFrame,
  required VideoParams Function() current,
  required Stream<VideoParams> changes,
  ValueListenable<Rect?>? texture,
  required Duration timeout,
}) async {
  final ready = Completer<void>();
  var params = current();
  void checkOutput() {
    if (ready.isCompleted) return;
    if (texture == null) {
      if ((params.dw ?? 0) > 0 && (params.dh ?? 0) > 0) ready.complete();
      return;
    }
    final size = windowsVideoSize(params);
    final rect = texture.value;
    if (size == null || rect == null || rect.width <= 1 || rect.height <= 1) {
      return;
    }
    if (rect.width == size.x && rect.height == size.y) {
      ready.complete();
      return;
    }
    // ANGLE 初始化失败也会自动回退软渲染，尺寸取整顺序与 FitSoftwareFrame 一致。
    var w = size.x, h = size.y;
    if (w > 1920) {
      h = h * 1920 ~/ w;
      w = 1920;
    }
    if (h > 1080) {
      w = w * 1080 ~/ h;
      h = 1080;
    }
    if (rect.width == w && rect.height == h) ready.complete();
  }

  checkOutput();
  final subscription = ready.isCompleted
      ? null
      : changes.listen((value) {
          params = value;
          checkOutput();
        });
  texture?.addListener(checkOutput);
  try {
    await Future.wait([
      firstFrame,
      ready.future,
    ], eagerError: true).timeout(timeout);
  } finally {
    texture?.removeListener(checkOutput);
    await subscription?.cancel();
  }
}
