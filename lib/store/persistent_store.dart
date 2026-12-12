import 'dart:async';

import 'package:iris/store/persistence/json_persistence.dart';
import 'package:iris/store/persistence/key_value_store.dart';
import 'package:iris/utils/logger.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_zustand/flutter_zustand.dart';

abstract class PersistentStore<T> extends Store<T> {
  // ignore: use_super_parameters — keep a copy of the initial state for explicit reset.
  PersistentStore(T initialState, this.persistence)
    : _initialState = initialState,
      super(initialState) {
    _init();
  }

  @protected
  final JsonPersistence<T> persistence;

  final T _initialState;
  final Completer<void> _ready = Completer<void>();

  T get _defaultStateForReset => _initialState;

  bool _isLoaded = false;
  Object? _loadError;

  /// Whether the persisted state has been loaded (successfully or not).
  bool get isLoaded => _isLoaded;

  /// 加载失败原因；null 表示成功或 key 不存在。
  Object? get loadError => _loadError;

  /// 加载结束（成功 / 不存在 / 失败都会完成）。启动时等待它，避免用户操作
  /// 和迟到的 `set(loaded)` 打架。
  Future<void> get ready => _ready.future;

  Future<void> _init() async {
    try {
      final loaded = await load();
      if (loaded != null) {
        set(loaded);
      }
    } catch (e) {
      // 读失败 != 没有数据。记录错误并拒绝后续覆盖写入。
      _loadError = e;
      logger('Failed to load $runtimeType: $e');
    } finally {
      _isLoaded = true;
      if (!_ready.isCompleted) _ready.complete();
    }
  }

  /// 子类只负责"怎么从持久化数据变成状态"，失败必须抛出，
  /// 返回 null 仅表示真的没有持久化数据。
  Future<T?> load();

  @protected
  Future<T?> loadPersisted() => persistence.load();

  /// 默认保存入口：加载失败时宁可不写，也不要用默认值覆盖原文件。
  @mustCallSuper
  Future<void> save(T state) async {
    if (!_isLoaded) {
      await ready;
      // The argument may have been captured from the pre-load default state.
      state = this.state;
    }
    if (_loadError != null) {
      logger('Refusing to overwrite $runtimeType after a failed load');
      return;
    }
    await persistence.save(state);
  }

  Object? get saveError => _loadError ?? persistence.lastSaveError;

  /// 旧版加密存储里是否还有没搬过来的数据。
  ///
  /// 与 [loadError] / [saveError] 分开：store 本身读写正常，只是旧数据没搬过来。
  /// 界面可以给一条不阻塞的提示，但不该提供「归档重置」这类破坏性入口。
  bool get hasPendingLegacyData => persistence.legacyDataPending;

  /// 最近一次旧版迁移读取失败的原因；null 表示能读到（或后端里没有数据）。
  Object? get legacyMigrationError => persistence.legacyMigrationError;

  /// 用户在「关于」里点「重试迁移」：把旧版数据搬进当前后端并替换内存状态。
  ///
  /// 只有用户明确点击才会覆盖已存在的主档（自动迁移只在主档缺失时发生）。
  /// 返回 false 表示旧后端里已经没有可迁移的数据。
  Future<bool> retryLegacyMigration() async {
    await ready;
    final value = await persistence.migrateLegacy();
    if (value == null) return false;
    // 主档已经用旧数据重写成功：之前那次读失败不再成立（与 [retryLoad] 一致）。
    _loadError = null;
    persistence.clearSaveError();
    set(value);
    return true;
  }

  /// Whether the underlying store can archive its raw source before a reset.
  bool get canArchiveFailedState =>
      persistence.store is RecoverableKeyValueStore;

  /// 本地状态读写失败后，只有用户明确要求才丢弃坏档并恢复默认值。
  ///
  /// 先把原始 JSON 改名保留为 `.corrupt-<时间戳>`，再删正式 key；任一步失败都
  /// 不清错误，避免 UI 显示「已重置」但原档/错误状态不一致。
  Future<List<String>> resetFailedState() async {
    await ready;
    if (loadError == null && persistence.lastSaveError == null) {
      throw StateError('当前没有需要重置的持久化错误');
    }
    final archived = await persistence.preserveCorruptData();
    await persistence.store.delete(persistence.key);
    // delete 完成后清除内存错误，再通过正常入口写入默认状态。
    // 若默认状态写入失败，saveError 会保留供 UI 提示，不会伪报成功。
    _loadError = null;
    persistence.clearSaveError();
    set(_defaultStateForReset);
    await persistence.save(_defaultStateForReset);
    await persistence.flush();
    if (persistence.lastSaveError != null) {
      throw StateError('默认状态写入失败：${persistence.lastSaveError}');
    }
    return archived;
  }

  /// 用户在「关于」里要求「稍后重试」：只重新读取 / 重写，不删数据、不写默认值。
  ///
  /// secure storage (keystore 暂时不可用) 这类故障常常是暂时的；给用户一个
  /// 「重启 / 稍后再试」的路径，比直接「保留坏档并重置」（安全存储后端没有
  /// 备份，重置会删掉全部存储连接与收藏）损失小得多。
  Future<void> retryLoad() async {
    await ready;
    final loadFailure = _loadError;
    if (loadFailure != null) {
      final loaded = await persistence.load();
      _loadError = null;
      persistence.clearSaveError();
      if (loaded != null) set(loaded);
      return;
    }
    // 只有写失败: 重试写入当前内存状态，读取磁盘会丢掉未落盘的修改。
    await save(state);
    if (persistence.lastSaveError != null) {
      throw StateError('重新写入失败：${persistence.lastSaveError}');
    }
  }

  /// Wait for pending writes and surface a failure to callers such as exit-save.
  Future<void> flush() async {
    await ready;
    final error = _loadError;
    if (error != null) Error.throwWithStackTrace(error, StackTrace.current);
    await persistence.flush();
  }

  @override
  @mustCallSuper
  Future<void> dispose() async {
    await ready;
    await save(state);
    await super.dispose();
  }
}
