import 'dart:io';
import 'package:iris/utils/platform.dart';
import 'package:path/path.dart' as p;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:iris/info.dart';
import 'package:iris/widgets/dialogs/show_release_dialog.dart';
import 'package:iris/widgets/popups/settings/dependencies.dart';
import 'package:iris/utils/get_latest_release.dart';
import 'package:iris/utils/get_localizations.dart';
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

class About extends HookWidget {
  const About({super.key});

  static const title = 'About';

  @override
  Widget build(BuildContext context) {
    final t = getLocalizations(context);
    final packageInfo = useState<PackageInfo?>(null);
    final noNewVersion = useState(false);
    final resetBusy = useState(false);
    final resetMessage = useState<String?>(null);
    final stores = <(String, PersistentStore<dynamic>)>[
      ('设置', useAppStore()),
      ('播放队列', usePlayQueueStore()),
      ('历史', useHistoryStore()),
      ('存储 / 收藏', useStorageStore()),
    ];
    final failures = [
      for (final (label, store) in stores)
        if (PersistenceHealth.failureFor(label, store) case final failure?)
          failure,
    ];

    useEffect(() {
      void getPackageInfo() async =>
          packageInfo.value = await PackageInfo.fromPlatform();

      getPackageInfo();
      return null;
    }, []);

    final scheme = Theme.of(context).colorScheme;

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
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (packageInfo.value != null)
                    Text(
                      packageInfo.value!.version,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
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
                      '本地状态读取/保存失败：本次改动可能不会保存。原始文件未删除。',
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
                                '${failure.label}: ${failure.error}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: scheme.onErrorContainer),
                              ),
                            ),
                            TextButton(
                              onPressed: resetBusy.value
                                  ? null
                                  : () async {
                                      final confirmed = await showDialog<bool>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          title: const Text('保留坏档并重置？'),
                                          content: Text(
                                            failure.canArchive
                                                ? '将先把「${failure.label}」的原始 JSON 改名保留为 .corrupt-时间戳，\n'
                                                    '再清空该项并写入默认状态。可在应用数据目录手工恢复。'
                                                : '此项使用系统安全存储，无法导出原始密文。确认后只会清除此项并恢复默认状态；'
                                                    '普通设置会保留。',
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () => Navigator.pop(ctx, false),
                                              child: Text(t.cancel),
                                            ),
                                            TextButton(
                                              onPressed: () => Navigator.pop(ctx, true),
                                              child: const Text('保留坏档并重置'),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (confirmed != true) return;
                                      resetBusy.value = true;
                                      try {
                                        final archived = await failure.reset();
                                        resetMessage.value = !failure.canArchive
                                            ? '${failure.label} 已重置；该后端使用安全存储，无法导出原始密文。'
                                            : archived.isEmpty
                                            ? '${failure.label} 已重置；没有找到可归档的文件。'
                                            : '${failure.label} 已重置。坏档已保留：\\n${archived.join('\\n')}';
                                      } catch (e) {
                                        resetMessage.value = '重置失败，原始数据仍保留：$e';
                                      } finally {
                                        resetBusy.value = false;
                                      }
                                    },
                              child: const Text('重置…'),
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
        PanelSection(
          children: [
            SettingRow(
              icon: Icons.update_rounded,
              label: t.check_update,
              value: noNewVersion.value ? t.no_new_version : null,
              onTap: () async {
                if (isMsix()) {
                  launchURL(
                    'ms-windows-store://pdp/?ProductId=${INFO.msStoreId}',
                  );
                  return;
                }
                noNewVersion.value = false;
                final release = await getLatestRelease();
                if (release != null && context.mounted) {
                  showReleaseDialog(context, release: release);
                } else {
                  noNewVersion.value = true;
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
      ],
    );
  }
}
