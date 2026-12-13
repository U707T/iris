import 'dart:io';

import 'package:iris/utils/platform.dart';
import 'package:path/path.dart' as p;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:iris/info.dart';
import 'package:iris/l10n/app_localizations.dart';
import 'package:iris/widgets/dialogs/backup_actions.dart';
import 'package:iris/widgets/dialogs/show_release_dialog.dart';
import 'package:iris/widgets/popups/settings/dependencies.dart';
import 'package:iris/utils/get_latest_release.dart';
import 'package:iris/utils/get_localizations.dart';
import 'package:iris/utils/diagnostic_log.dart';
import 'package:iris/utils/logger.dart';
import 'package:iris/utils/url.dart';
import 'package:iris/widgets/panel.dart';
import 'package:iris/widgets/setting_row.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_history_store.dart';
import 'package:iris/store/use_play_queue_store.dart';
import 'package:iris/store/use_storage_store.dart';
import 'package:iris/store/persistent_store.dart';
import 'package:iris/hooks/ui/use_persistence_health.dart';
import 'package:package_info_plus/package_info_plus.dart';

bool isMsix() {
  if (!isWindows) {
    return false;
  }
  String resolvedExecutablePath = Platform.resolvedExecutable;
  String path = p.dirname(resolvedExecutablePath);
  String manifestPath = p.join(path, 'AppxManifest.xml');
  return File(manifestPath).existsSync();
}

/// 持久化错误来源的本地化名称。
String persistenceStoreLabel(AppLocalizations t, PersistenceStoreKind kind) =>
    switch (kind) {
      PersistenceStoreKind.settings => t.settings,
      PersistenceStoreKind.playQueue => t.play_queue,
      PersistenceStoreKind.history => t.history,
      PersistenceStoreKind.storage => '${t.storage} / ${t.favorites}',
    };

/// 检查更新失败原因的短文案。
String updateCheckErrorLabel(AppLocalizations t, UpdateCheckError error) =>
    switch (error) {
      UpdateCheckError.network => t.update_error_network,
      UpdateCheckError.server => t.update_error_server,
      UpdateCheckError.metadata => t.update_error_metadata,
    };

class About extends HookWidget {
  const About({super.key});

  static const title = 'About';

  @override
  Widget build(BuildContext context) {
    final t = getLocalizations(context);
    final packageInfo = useState<PackageInfo?>(null);
    // 右侧只放一行「已是最新 / 检查失败」，失败原因走 SnackBar；两件事不能合并成
    // 同一个「没有新版本」。
    final updateMessage = useState<String?>(null);
    final resetBusy = useState(false);
    final resetMessage = useState<String?>(null);
    final legacyBusy = useState(false);
    final legacyMessage = useState<String?>(null);
    final stores = <(PersistenceStoreKind, PersistentStore<dynamic>)>[
      (PersistenceStoreKind.settings, useAppStore()),
      (PersistenceStoreKind.playQueue, usePlayQueueStore()),
      (PersistenceStoreKind.history, useHistoryStore()),
      (PersistenceStoreKind.storage, useStorageStore()),
    ];
    final failures = [
      for (final (kind, store) in stores)
        ?PersistenceHealth.failureFor(kind, store),
    ];
    // 旧版加密存储里还有没搬过来的数据：不影响读写，给一条不阻塞的提示和
    // 一个「重试迁移」入口，但不提供「归档重置」这类破坏性入口。
    final legacyMigrations = [
      for (final (kind, store) in stores)
        if (store.hasPendingLegacyData)
          (label: persistenceStoreLabel(t, kind), store: store),
    ];

    useEffect(() {
      void getPackageInfo() async =>
          packageInfo.value = await PackageInfo.fromPlatform();

      getPackageInfo();
      return null;
    }, []);

    final scheme = Theme.of(context).colorScheme;

    Future<void> retryFailure(PersistenceFailure failure) async {
      final label = persistenceStoreLabel(t, failure.kind);
      resetBusy.value = true;
      try {
        await failure.retry();
        if (!context.mounted) return;
        resetMessage.value = t.persistence_retry_succeeded;
      } catch (e) {
        if (!context.mounted) return;
        resetMessage.value = t.persistence_retry_failed('$label: $e');
      } finally {
        if (context.mounted) resetBusy.value = false;
      }
    }

    Future<void> retryLegacyMigration(
      PersistentStore<dynamic> store,
      String label,
    ) async {
      legacyBusy.value = true;
      legacyMessage.value = null;
      try {
        final migrated = await store.retryLegacyMigration();
        if (!context.mounted) return;
        legacyMessage.value = migrated
            ? t.legacy_migration_done(label)
            : t.legacy_migration_nothing(label);
      } catch (e) {
        if (!context.mounted) return;
        legacyMessage.value = t.legacy_migration_failed(label, '$e');
      } finally {
        if (context.mounted) legacyBusy.value = false;
      }
    }

    Future<void> resetFailure(PersistenceFailure failure) async {
      final label = persistenceStoreLabel(t, failure.kind);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(t.persistence_reset_title),
          content: Text(
            failure.canArchive
                ? t.persistence_reset_archivable(label)
                : t.persistence_reset_secure,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(t.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t.persistence_reset_confirm),
            ),
          ],
        ),
      );
      if (confirmed != true) return;

      resetBusy.value = true;
      try {
        final archived = await failure.reset();
        if (!context.mounted) return;
        resetMessage.value = !failure.canArchive
            ? t.persistence_reset_result_secure(label)
            : archived.isEmpty
            ? t.persistence_reset_result_no_archive(label)
            : t.persistence_reset_result_archived(label, archived.join('\n'));
      } catch (e) {
        if (!context.mounted) return;
        resetMessage.value = t.persistence_reset_failed('$e');
      } finally {
        if (context.mounted) resetBusy.value = false;
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Image.asset('assets/images/logo_transparent.png'),
              ),
              const SizedBox(width: 16),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    INFO.title,
                    style: Theme.of(context).textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  if (packageInfo.value != null)
                    Text(
                      packageInfo.value!.version,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (failures.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.errorContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.persistence_about_heading,
                      style: TextStyle(color: scheme.onErrorContainer),
                    ),
                    const SizedBox(height: 8),
                    for (final failure in failures)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${persistenceStoreLabel(t, failure.kind)}: '
                                '${failure.error}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: scheme.onErrorContainer,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: resetBusy.value
                                  ? null
                                  : () => retryFailure(failure),
                              child: Text(t.persistence_retry),
                            ),
                            TextButton(
                              onPressed: resetBusy.value
                                  ? null
                                  : () => resetFailure(failure),
                              child: Text(t.reset),
                            ),
                          ],
                        ),
                      ),
                    if (resetMessage.value != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: SelectableText(
                          resetMessage.value!,
                          style: TextStyle(color: scheme.onErrorContainer),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        for (final pending in legacyMigrations)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    t.legacy_migration_pending(pending.label),
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
                TextButton(
                  onPressed: legacyBusy.value
                      ? null
                      : () =>
                            retryLegacyMigration(pending.store, pending.label),
                  child: Text(t.legacy_migration_retry),
                ),
              ],
            ),
          ),
        if (legacyMessage.value != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 12, 8),
            child: Text(
              legacyMessage.value!,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        PanelSection(
          children: [
            SettingRow(
              icon: Icons.update_rounded,
              label: t.check_update,
              value: updateMessage.value,
              onTap: () async {
                if (isMsix()) {
                  launchURL(
                    'ms-windows-store://pdp/?ProductId=${INFO.msStoreId}',
                  );
                  return;
                }
                updateMessage.value = null;
                final result = await checkLatestRelease();
                if (!context.mounted) return;
                switch (result.status) {
                  case UpdateCheckStatus.updated:
                    showReleaseDialog(context, release: result.release!);
                  case UpdateCheckStatus.upToDate:
                  case UpdateCheckStatus.unsupported:
                    // 平台没有内置更新入口时保持原来的「没有新版本」语义，
                    // 不把「本平台不提供」升级成一条错误提示。
                    updateMessage.value = t.no_new_version;
                  case UpdateCheckStatus.failed:
                    final reason = updateCheckErrorLabel(
                      t,
                      result.error ?? UpdateCheckError.network,
                    );
                    // 查不到 != 已是最新：行内留一个可再点一次的失败标记，
                    // 原因用 SnackBar 给全（行内只有一行宽度）。
                    updateMessage.value = t.update_check_failed;
                    // 连点「检查更新」时先收掉上一条，不要叠一摞 SnackBar。
                    ScaffoldMessenger.maybeOf(context)
                      ?..hideCurrentSnackBar()
                      ..showSnackBar(
                        SnackBar(
                          content: Text(t.update_check_failed_reason(reason)),
                        ),
                      );
                }
              },
            ),
            SettingRow(
              icon: Icons.code_rounded,
              label: t.source_code,
              value: 'GitHub',
              onTap: () => launchURL(INFO.githubUrl),
            ),
            SettingRow(
              icon: Icons.person_rounded,
              label: t.author,
              value: INFO.author,
              onTap: () => launchURL(INFO.authorUrl),
            ),
            SettingRow(
              icon: Icons.inventory_2_rounded,
              label: t.dependencies,
              onTap: () => showDependenciesDialog(context),
            ),
          ],
        ),
        // 队列 / 历史只存在于应用数据目录: 坏档时（归档后）只能重置，换机也没
        // 有备份路径。导出 / 导入放在这里，和「保留坏档再重置」同一页。
        PanelSection(
          children: [
            if (isWindows)
              SettingRow(
                icon: Icons.description_outlined,
                label: t.export_diagnostic_log,
                value: t.diagnostic_log_includes_paths,
                onTap: () async {
                  try {
                    final path = await exportDiagnosticLog();
                    if (!context.mounted || path == null) return;
                    ScaffoldMessenger.maybeOf(context)
                      ?..hideCurrentSnackBar()
                      ..showSnackBar(
                        SnackBar(
                          content: Text(
                            t.diagnostic_log_saved(path.toFilePath()),
                          ),
                        ),
                      );
                  } catch (error) {
                    logger('Export diagnostic log failed: $error');
                    if (!context.mounted) return;
                    ScaffoldMessenger.maybeOf(context)
                      ?..hideCurrentSnackBar()
                      ..showSnackBar(
                        SnackBar(
                          content: Text(
                            t.diagnostic_log_export_failed('$error'),
                          ),
                        ),
                      );
                  }
                },
              ),
            SettingRow(
              icon: Icons.playlist_add_rounded,
              label: t.export_play_queue,
              value: 'JSON',
              onTap: () => exportPlayQueue(context, asM3u8: false),
            ),
            SettingRow(
              icon: Icons.queue_music_rounded,
              label: t.export_queue_m3u8,
              onTap: () => exportPlayQueue(context, asM3u8: true),
            ),
            SettingRow(
              icon: Icons.history_rounded,
              label: t.export_play_history,
              value: 'JSON',
              onTap: () => exportPlayHistory(context),
            ),
            SettingRow(
              icon: Icons.restore_rounded,
              label: t.import_backup,
              onTap: () => importBackup(context),
            ),
          ],
        ),
      ],
    );
  }
}

/// 独立的「关于」面板：持久化 Banner 的「查看」按钮直达这里。
///
/// 设置页里关于只是其中一段（还要先点开设置、再翻到最下面）；从 Banner
/// 进来时用户要找的是恢复入口，不该再绕一圈。
class AboutPanel extends StatelessWidget {
  const AboutPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final t = getLocalizations(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        PanelHeader(title: Text(t.about)),
        const PanelDivider(),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: const [About()],
          ),
        ),
      ],
    );
  }
}
