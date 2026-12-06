import 'package:flutter_test/flutter_test.dart';
import 'package:iris/utils/replay_gain.dart';

/// 音量均衡（B5 的姊妹项 A5）：
/// - 开关映射到 libmpv 的 `replaygain=track` / `no`；
/// - 读回值和期望不一致（libmpv 没编译 replaygain 支持）时返回 false，
///   由调用方继续正常播放，**不能**抛错或弹窗；
/// - 方法调用抛异常同理。
void main() {
  test('开关映射到 mpv 选项值', () {
    expect(replayGainValueFor(true), 'track');
    expect(replayGainValueFor(false), 'no');
  });

  test('写入并读回一致时返回 true', () async {
    final props = <String, String>{};
    final applied = await verifyReplayGainApplied(
      setProperty: (name, value) async => props[name] = value,
      getProperty: (name) async => props[name] ?? '',
      enabled: true,
    );

    expect(applied, isTrue);
    expect(props['replaygain'], 'track');
  });

  test('读回值不一致（后端不支持）时静默降级', () async {
    var set = 0;
    final applied = await verifyReplayGainApplied(
      setProperty: (name, value) async => set++,
      // media_kit 的 setProperty 会丢掉 mpv 状态码：写入"成功"但读回还是旧值
      getProperty: (name) async => 'no',
      enabled: true,
    );

    expect(set, 1);
    expect(applied, isFalse);
  });

  test('原生调用抛异常时不把播放带崩', () async {
    final applied = await verifyReplayGainApplied(
      setProperty: (name, value) async => throw StateError('unsupported'),
      getProperty: (name) async => '',
      enabled: true,
    );

    expect(applied, isFalse);
  });

  test('关闭时同样写回 no（用户中途关掉要真正生效）', () async {
    String? wrote;
    final applied = await verifyReplayGainApplied(
      setProperty: (name, value) async => wrote = value,
      getProperty: (name) async => 'no',
      enabled: false,
    );

    expect(wrote, 'no');
    expect(applied, isTrue);
  });
}
