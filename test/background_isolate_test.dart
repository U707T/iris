import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:iris/utils/background_isolate.dart';

/// 启动路径上的同步磁盘/网络枚举必须能在超时后放弃（见 local.dart）：
/// 这里锁住后台 isolate 的这一层语义 —— 结果透传、异常降级为 null、
/// 超时返回 null 而不是把调用方永远挂住。
void main() {
  test('后台计算结果原样返回', () async {
    expect(await runInBackground(() => 42), 42);
  });

  test('支持异步计算', () async {
    final result = await runInBackground(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return 'done';
    });
    expect(result, 'done');
  });

  test('后台计算抛错时返回 null（调用方走降级路径）', () async {
    final result = await runInBackground<int>(
      () => throw StateError('boom'),
    );
    expect(result, isNull);
  });

  test('超时后返回 null 并终止后台 isolate', () async {
    final stopwatch = Stopwatch()..start();
    final result = await runInBackground<int>(
      () async {
        await Future<void>.delayed(const Duration(seconds: 5));
        return 1;
      },
      timeout: const Duration(milliseconds: 50),
    );
    stopwatch.stop();
    expect(result, isNull);
    // 不能等满 5 秒: 超时路径本来就是用来解掉"卡住几十秒"的。
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
  });
}
