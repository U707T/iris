import 'package:iris/utils/logger.dart';
import 'package:media_kit/media_kit.dart';

/// libmpv 的 `replaygain` 选项：关闭 / 按曲目标签 / 按专辑标签。
///
/// 只对带 ReplayGain 标签的音频生效；无标签的文件行为不变，所以默认关闭。
const String replayGainOff = 'no';
const String replayGainTrack = 'track';

/// 「音量均衡」开关对应的 libmpv 选项值。
String replayGainValueFor(bool enabled) => enabled ? replayGainTrack : replayGainOff;

/// 写入 `replaygain` 并读回校验。
///
/// media_kit 的 `setProperty` 会丢掉 mpv 的状态码（同 `playback_tls.dart`），
/// 而 libmpv 是否带 replaygain 支持取决于打包配置：读回值与期望不一致时
/// **只记日志、静默降级**（继续正常播放，不弹错），不能因为一个音量均衡让
/// 整个文件打不开。
Future<bool> verifyReplayGainApplied({
  required Future<void> Function(String, String) setProperty,
  required Future<String> Function(String) getProperty,
  required bool enabled,
}) async {
  final value = replayGainValueFor(enabled);
  try {
    await setProperty(
      'replaygain',
      value,
    ).timeout(const Duration(seconds: 3));
    final readBack = (await getProperty(
      'replaygain',
    ).timeout(const Duration(seconds: 3))).trim().toLowerCase();
    if (readBack == value) return true;
    logger(
      'ReplayGain not applied (requested $value, read back "$readBack"); '
      'continuing without it',
    );
    return false;
  } catch (e) {
    logger('ReplayGain unavailable: $e');
    return false;
  }
}

/// 在 `open()` 之前对原生播放器应用音量均衡设置。
///
/// 非原生后端（例如测试替身）直接跳过；读回失败不影响播放。
Future<void> applyReplayGain(
  Player player, {
  required bool enabled,
}) async {
  final native = player.platform;
  if (native is! NativePlayer) return;
  await verifyReplayGainApplied(
    setProperty: (name, value) => native.setProperty(name, value),
    getProperty: (name) => native.getProperty(name),
    enabled: enabled,
  );
}
