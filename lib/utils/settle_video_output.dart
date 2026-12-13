import 'dart:async';

import 'package:iris/utils/logger.dart';
import 'package:media_kit/media_kit.dart';

/// 视频输出是否已经拿到「最终」画面尺寸。
///
/// Windows 上暂停预载的视频往往只报编码尺寸 (`w` / `h`)；显示尺寸
/// (`dw` / `dh`，已按旋转方向换算) 要等解出一帧才有。先用编码尺寸建纹理、
/// 之后再改，会让共享的单线程渲染池在画面已经可见时重建纹理并换一个新的
/// texture id —— 表现就是连续切换时闪一下黑 / 卡一下。
bool hasCompleteDisplaySize(VideoParams params) {
  final dw = params.dw ?? 0;
  final dh = params.dh ?? 0;
  return dw > 0 && dh > 0;
}

/// 在槽位仍被「加载中」占位遮住时，把新媒体的显示尺寸定下来，并顺带让 mpv
/// 渲染出首帧（纹理在可见之前就已经有画面）。
///
/// 只用于**预载的邻项**：当前这一条要立刻给用户看，不能为了这个多等。
///
/// 过程有明确上限，失败只记日志；调用方可以照常展示这个槽位：
/// 1. 尺寸已经完整 → 立即返回，没有额外等待；
/// 2. 先给解码器一小段时间；
/// 3. 用户已经划到这一页（[isBackground] 返回 false）→ 立刻收手，别让预载的
///    优化变成用户看着转圈等待；
/// 4. 仍然只有编码尺寸 → 原地 seek 一次。暂停的播放器不会自己解码，这一步
///    让 mpv 解出当前帧，显示尺寸随之补齐（位置不变，不影响随后的播放）；
/// 5. 最后再等一次，超时就按「暂时只有编码尺寸」处理。
Future<bool> settleVideoOutput(
  Player player, {
  Duration firstWait = const Duration(milliseconds: 90),
  Duration nudgeWait = const Duration(milliseconds: 150),
  bool Function()? isBackground,
}) async {
  if (hasCompleteDisplaySize(player.state.videoParams)) return true;

  final settled = Completer<void>();
  void check(VideoParams params) {
    if (!settled.isCompleted && hasCompleteDisplaySize(params)) {
      settled.complete();
    }
  }

  final subscription = player.stream.videoParams.listen(check);
  try {
    // 有些文件 open 之后几十毫秒内就会补齐显示尺寸，先等一下最省事。
    try {
      await settled.future.timeout(firstWait);
      return true;
    } on TimeoutException {
      // 继续走兜底。
    }

    // 用户已经划到这一页了：不要再为预载质量多等，直接让它播。
    if (isBackground != null && !isBackground()) return false;

    // 已经在播的槽位会自己出帧，不要为此再 seek 一次。
    if (!player.state.playing) {
      try {
        await player
            .seek(player.state.position)
            .timeout(const Duration(milliseconds: 150));
      } catch (error) {
        logger('Short video display size nudge failed: $error');
      }
    }

    try {
      await settled.future.timeout(nudgeWait);
      return true;
    } on TimeoutException {
      logger(
        'Short video display size still incomplete: '
        '${player.state.videoParams}',
      );
      return false;
    }
  } catch (error) {
    logger('Short video display size settle failed: $error');
    return false;
  } finally {
    await subscription.cancel();
  }
}
