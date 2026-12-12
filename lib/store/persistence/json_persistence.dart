import 'dart:async';
import 'dart:convert';

import 'package:iris/store/persistence/key_value_store.dart';
import 'package:iris/utils/logger.dart';

typedef JsonFromMap<T> = T Function(Map<String, dynamic> json);
typedef JsonToMap<T> = Map<String, dynamic> Function(T value);
typedef JsonMigration = Map<String, dynamic> Function(Map<String, dynamic>);

/// 带 schema 版本、原子替换和写入合并的 JSON 持久化。
///
/// 落盘格式：
/// ```json
/// {"schema": 1, "data": {...}}
/// ```
/// 没有 `schema` 的旧裸 JSON 会按 v1 读取，并在下一次保存时升级。
class JsonPersistence<T> {
  JsonPersistence({
    required this.store,
    required this.key,
    required this.fromJson,
    required this.toJson,
    this.schemaVersion = 1,
    this.migrations = const {},
    this.legacyStore,
    this.legacyKey,
    this.onLoaded,
  });

  final KeyValueStore store;
  final String key;
  final JsonFromMap<T> fromJson;
  final JsonToMap<T> toJson;
  final int schemaVersion;
  final Map<int, JsonMigration> migrations;

  /// 旧版本使用另一个后端（例如从 secure storage 迁到文件）时读取一次。
  final KeyValueStore? legacyStore;
  final String? legacyKey;

  /// 解码后的补丁，例如 `autoPlay` 要按启动参数覆盖。
  final T Function(T value)? onLoaded;

  String? _pending;
  int _pendingGeneration = 0;
  int _latestSaveGeneration = 0;
  bool _writing = false;
  Completer<void>? _waiters;

  /// 最近一次写入错误（不向 UI 抛，避免 unawaited save 变成未捕获异常）。
  Object? lastSaveError;

  /// 旧版加密存储迁移读取失败的原因；null 表示这一轮没有可读的旧数据或读取正常。
  ///
  /// 与 [lastSaveError] 分开：迁移是"尽力而为"的一次性动作，失败只跳过迁移，
  /// 既不代表主后端坏了，也不该让调用方拒绝写入。
  Object? legacyMigrationError;

  /// 旧版加密存储里是否还有没搬过来的数据（读取失败也算：读不到就不能说迁完了）。
  ///
  /// 单独记一个标记而不是只看 [legacyMigrationError]：读取成功但主档已经写过
  /// （迁移失败之后用户又改了设置）时，旧数据同样还留在后端里。
  bool legacyDataPending = false;

  /// 保留底层持久化源，返回所有归档路径（无法导出的后端返回空列表）。
  Future<List<String>> preserveCorruptData() async {
    if (store is RecoverableKeyValueStore) {
      return (store as RecoverableKeyValueStore).preserveCorrupt(key);
    }
    return const [];
  }

  void clearSaveError() => lastSaveError = null;

  Future<T?> load() async {
    try {
      var raw = await store.read(key);

      if (legacyStore != null && legacyKey != null) {
        // 旧版加密存储的读取是独立的一次性迁移：每次都试读一次，这样主档已经
        // 写过（迁移失败之后用户又改了设置）时也知道旧数据还在，提示与「重试
        // 迁移」入口才不会只出现在出故障的那一次会话里。
        // 读取失败只跳过这一轮迁移并保留原档，不能把整个 store 判成坏档 ——
        // 只有主后端 store.read(key) 失败才向上抛。
        String? legacyRaw;
        try {
          legacyRaw = await legacyStore!.read(legacyKey!);
          legacyMigrationError = null;
        } catch (e) {
          legacyMigrationError = e;
          legacyDataPending = true;
          logger(
            'Legacy migration skipped ($legacyKey): $e '
            '(old data kept, continuing with the main store)',
          );
        }

        if (legacyRaw != null) {
          if (raw == null) {
            final value = _decode(legacyRaw);
            // 先确认新后端写成功，再删旧数据；中途失败旧数据仍在。
            await store.write(key, _encode(value));
            try {
              await legacyStore!.delete(legacyKey!);
            } catch (e) {
              logger('Legacy data delete failed ($legacyKey): $e');
            }
            legacyDataPending = false;
            return value;
          }
          // 主档已经有了（迁移失败期间写入的状态）：不自动覆盖，交给用户在
          // 「关于 → 重试迁移」里决定，避免静默丢掉新写入的设置 / 队列 / 历史。
          legacyDataPending = true;
        } else if (legacyMigrationError == null) {
          legacyDataPending = false;
        }
      }

      if (raw == null) return null;
      return _decode(raw);
    } catch (e) {
      logger('Load $key failed: $e');
      rethrow;
    }
  }

  /// 把旧版加密存储里的数据搬进当前后端（关于页「重试迁移」用它）。
  ///
  /// 与 [load] 的自动迁移不同，这里**允许覆盖已存在的主档** —— 只有用户明确
  /// 点击才会走到，因为自动覆盖会静默丢掉迁移失败之后新写入的状态。
  /// 返回 null 表示旧后端里已经没有数据；失败会抛异常并记在
  /// [legacyMigrationError] 里。
  Future<T?> migrateLegacy() async {
    if (legacyStore == null || legacyKey == null) return null;
    try {
      final legacyRaw = await legacyStore!.read(legacyKey!);
      legacyMigrationError = null;
      if (legacyRaw == null) {
        legacyDataPending = false;
        return null;
      }
      final value = _decode(legacyRaw);
      await store.write(key, _encode(value));
      try {
        await legacyStore!.delete(legacyKey!);
      } catch (e) {
        logger('Legacy data delete failed ($legacyKey): $e');
      }
      legacyDataPending = false;
      return value;
    } catch (e) {
      legacyMigrationError = e;
      legacyDataPending = true;
      logger('Legacy migration retry failed ($legacyKey): $e');
      rethrow;
    }
  }

  Future<void> save(T state) {
    final generation = ++_latestSaveGeneration;
    String encoded;
    try {
      encoded = _encode(state);
    } catch (e) {
      lastSaveError = e;
      logger('Encode $key failed: $e');
      return Future<void>.value();
    }

    _pending = encoded;
    _pendingGeneration = generation;
    final completer = _waiters ??= Completer<void>();
    if (!_writing) {
      unawaited(_drain());
    }
    return completer.future;
  }

  /// 合并写入：同一时刻只有一个后端写操作，排队期间只保留最新快照。
  Future<void> _drain() async {
    _writing = true;
    try {
      while (_pending != null) {
        final value = _pending!;
        final generation = _pendingGeneration;
        _pending = null;
        try {
          await store.write(key, value);
          if (generation == _latestSaveGeneration) lastSaveError = null;
        } catch (e) {
          if (generation == _latestSaveGeneration) lastSaveError = e;
          // 不中断：后面可能已经排了更新的快照。
          logger('Save $key failed: $e');
        }
      }
    } finally {
      _writing = false;
      final waiters = _waiters;
      _waiters = null;
      waiters?.complete();
    }

    if (_pending != null && !_writing) {
      unawaited(_drain());
    }
  }

  /// Saves retain errors for UI observation; explicit flush reports failure.
  Future<void> flush() async {
    while (_writing || _pending != null) {
      final waiter = _waiters;
      if (waiter != null) await waiter.future;
    }
    final error = lastSaveError;
    if (error != null) Error.throwWithStackTrace(error, StackTrace.current);
  }

  T _decode(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Persisted state is not a JSON object');
    }

    final map = Map<String, dynamic>.from(decoded);
    Map<String, dynamic> data;
    int version;

    if (!map.containsKey('schema')) {
      // v1 之前的裸 JSON: 按 v1 处理, 后续版本仍需走迁移链。
      version = 1;
      data = map;
    } else {
      final rawVersion = map['schema'];
      if (rawVersion is! int) {
        throw const FormatException('Invalid schema version');
      }
      if (rawVersion > schemaVersion) {
        throw StateError(
          'Persisted $key schema $rawVersion is newer than $schemaVersion',
        );
      }
      final rawData = map['data'];
      if (rawData is! Map) {
        throw const FormatException('Missing schema data');
      }
      version = rawVersion;
      data = Map<String, dynamic>.from(rawData);
    }

    for (var v = version; v < schemaVersion; v++) {
      final migration = migrations[v];
      if (migration == null) {
        throw StateError('No migration from $key schema $v');
      }
      data = migration(data);
    }

    final value = fromJson(data);
    return onLoaded?.call(value) ?? value;
  }

  String _encode(T value) =>
      jsonEncode({'schema': schemaVersion, 'data': toJson(value)});
}
