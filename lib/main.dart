import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:app_links/app_links.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_zustand/flutter_zustand.dart';
import 'package:iris/info.dart';
import 'package:iris/l10n/app_localizations.dart';
import 'package:iris/models/file.dart';
import 'package:iris/utils/check_content_type.dart';
import 'package:iris/pages/home/home.dart';
import 'package:iris/hooks/ui/use_persistence_health.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_history_store.dart';
import 'package:iris/store/use_play_queue_store.dart';
import 'package:iris/store/use_storage_store.dart';
import 'package:iris/theme.dart';
import 'package:iris/utils/data_migration.dart';
import 'package:iris/utils/logger.dart';
import 'package:iris/utils/picture_in_picture.dart';
import 'package:iris/utils/platform.dart';
import 'package:iris/utils/request_storage_permission.dart';
import 'package:iris/utils/window_state.dart';
import 'package:iris/utils/windows_a11y_compat.dart';
import 'package:iris/widgets/popup.dart';
import 'package:iris/widgets/popups/settings/about.dart';
import 'package:media_kit/media_kit.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:saf_util/saf_util.dart';
import 'package:window_manager/window_manager.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'globals.dart' as globals;

void main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) {
    logger('Flutter framework error: ${details.exception}\n${details.stack}');
    FlutterError.presentError(details);
  };
  ui.PlatformDispatcher.instance.onError = (error, stack) {
    logger('Uncaught platform error: $error\n$stack');
    return false;
  };
  logger(
    'arguments: ${arguments.map((argument) => _redactDiagnosticUri(argument)).toList()}',
  );
  logger('IRIS startup: ${DateTime.now().toIso8601String()}');
  // 兼容开关自身不能当作文档路径传给播放队列 (use_play_queue_store 会取 arguments[0])
  globals.arguments = List<String>.from(arguments)
    ..removeWhere((argument) =>
        argument == kDisableWindowsA11yArgument ||
        argument == kEnableWindowsA11yArgument);
  globals.disableWindowsA11y = shouldDisableWindowsA11y(
    isWindows: Platform.isWindows,
    environment: Platform.environment,
    arguments: arguments,
  );
  if (Platform.isWindows) {
    logger(
      globals.disableWindowsA11y
          ? 'Windows accessibility disabled by default compat mode '
              '(engine crash workaround, flutter/flutter#175041; '
              'set IRIS_ENABLE_WINDOWS_A11Y=1 to opt out)'
          : 'Windows accessibility enabled by opt-out flag '
              '(engine crash workaround off, flutter/flutter#175041)',
    );
  }

  // 从上游目录迁移旧数据, 必须早于任何 store 读取。
  final migrated = await dataMigration();
  if (migrated) logger('Legacy data migrated');

  MediaKit.ensureInitialized();

  // 画中画能力只探测一次 (结果写进 globals): 设置页的开关、「更多」菜单的
  // 入口、播放页的自动进入都读那一份, 不在 build 里反复问原生。
  await PictureInPicture.detectSupport();


  final appLinks = AppLinks();
  final initUri = await appLinks.getInitialLinkString();

  if (initUri != null) {
    logger('initUri: ${_redactDiagnosticUri(initUri)}');
    globals.initUri = initUri;
  }

  // 先把持久化状态读完再显示 UI: 避免"打开即操作"被迟到的 load 覆盖,
  // 也免去各 hook 轮询 3 秒 isLoaded。
  await _bootstrapPersistentStores();

  if (isDesktop) {
    await windowManager.ensureInitialized();

    // 记忆的窗口尺寸直接进 WindowOptions: 先以 1280x720 显示、首帧后再
    // setBounds，每次启动都会看到窗口"闪一下再跳过去"。位置没法放进
    // WindowOptions（没有 position 字段），由 applySavedWindowState 在
    // show() 之前补上。
    final appState = useAppStore().state;
    final Rect? savedBounds = appState.rememberWindowSize
        ? windowBoundsFromState(appState.windowBounds)
        : null;

    WindowOptions windowOptions = WindowOptions(
      size: savedBounds?.size ?? const Size(1280, 720),
      minimumSize: globals.minimumWindowSize,
      center: savedBounds == null,
      backgroundColor: Colors.transparent,
      skipTaskbar: false,
      titleBarStyle: TitleBarStyle.hidden,
    );

    windowManager.waitUntilReadyToShow(windowOptions, () async {
      // 窗口此刻还是隐藏的: 在这里贴位置 / 最大化，用户看不到跳动。
      await applySavedWindowState();
      await windowManager.show();
      await windowManager.focus();
    });
  }

  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

  runApp(const StoreScope(child: MyApp()));
}

Future<void> _bootstrapPersistentStores() async {
  // AppStore 先加载: PlayQueueStore 处理命令行 / Intent 时会写 autoPlay。
  final appStore = useAppStore();
  await _waitForStores([appStore.ready], 'AppStore', const Duration(seconds: 3));

  final historyStore = useHistoryStore();
  final storageStore = useStorageStore();
  final playQueueStore = usePlayQueueStore();
  await _waitForStores(
    [historyStore.ready, storageStore.ready, playQueueStore.ready],
    'stores',
    const Duration(seconds: 5),
  );
}

Future<void> _waitForStores(
  List<Future<void>> waiters,
  String label,
  Duration timeout,
) async {
  try {
    await Future.wait(waiters).timeout(timeout);
  } catch (e) {
    // 超时 / 读失败都已经记录在 store.loadError 里, 这里只保证 UI 能启动;
    // 加载失败的 store 会拒绝后续覆盖写入。
    logger('Waiting for $label failed: $e');
  }
}

String _redactDiagnosticUri(String uri) {
  final parsed = Uri.tryParse(uri);
  if (parsed == null) return uri;
  final sanitized = parsed.replace(
    userInfo: parsed.userInfo.isEmpty ? null : '[credentials-redacted]',
    queryParameters: {
      for (final entry in parsed.queryParameters.entries)
        entry.key: switch (entry.key.toLowerCase()) {
          'token' ||
          'access_token' ||
          'password' ||
          'passwd' ||
          'secret' ||
          'signature' ||
          'sig' ||
          'auth' ||
          'api_key' ||
          'apikey' ||
          'client_secret' => '[redacted]',
          _ => entry.value,
        },
    },
  );
  return sanitized.toString();
}

class MyApp extends HookWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    useEffect(() {
      () async {
        globals.storagePermissionStatus = Platform.isAndroid
            ? await isAndroid11OrHigher()
                ? await Permission.manageExternalStorage.status
                : await Permission.storage.status
            : PermissionStatus.granted;
      }();
      return null;
    }, []);

    final persistenceHealth = usePersistenceHealth();
    ThemeMode themeMode =
        useAppStore().select(context, (state) => state.themeMode);
    String language = useAppStore().select(context, (state) => state.language);
    bool pureBlackTheme =
        useAppStore().select(context, (state) => state.pureBlackTheme);

    final appLinks = useMemoized(() => AppLinks());

    // 持久化 Banner 的「查看」需要在 `MaterialApp.builder` 里推路由，而 builder
    // 位于 Navigator 之上，`Navigator.of(context)` 拿不到它 —— 用一个全局 key。
    final navigatorKey = useMemoized(() => GlobalKey<NavigatorState>(), []);

    useEffect(() {
      if (!Platform.isAndroid) return null;
      return listenForMediaIntents(
        appLinks.stringLinkStream,
        initialUri: globals.initUri,
        resolve: (uri) async {
          final file = await SafUtil().documentFileFromUri(uri, false);
          if (file == null) return null;
          return fileItemFromUri(file.uri, name: file.name, size: file.length);
        },
        open: (file) async {
          unawaited(useAppStore().updateAutoPlay(true));
          await usePlayQueueStore().update(
            playQueue: [PlayQueueItem(file: file, index: 0)],
            index: 0,
          );
        },
      );
    }, [appLinks]);

    return DynamicColorBuilder(builder: (
      ColorScheme? lightDynamic,
      ColorScheme? darkDynamic,
    ) {
      final theme = getTheme(
        context: context,
        lightDynamic: lightDynamic,
        darkDynamic: darkDynamic,
        pureBlack: pureBlackTheme,
      );

      return MaterialApp(
        title: INFO.title,
        navigatorKey: navigatorKey,
        theme: theme.light,
        darkTheme: theme.dark,
        themeMode: themeMode,
        home: const Home(),
        builder: (context, child) {
          // 持久化失败不能只写日志：错误 store 会拒绝覆盖原 JSON，常驻 Banner 告知用户
          // 本次改动不会保存，并在设置 / 关于里提供「先保留坏档再重置」入口。
          // builder 在 Localizations 之下，可以安全取本地化文案（中/英随设置切换）。
          final t = AppLocalizations.of(context)!;
          final Widget withPersistenceWarning = persistenceHealth.hasFailure
              ? Column(
                  children: [
                    Material(
                      color: theme.light.colorScheme.errorContainer,
                      child: SafeArea(
                        bottom: false,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.warning_amber_rounded,
                                color: theme.light.colorScheme.onErrorContainer,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  t.persistence_banner,
                                  style: TextStyle(
                                    color: theme.light.colorScheme.onErrorContainer,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              TextButton(
                                onPressed: () => openAboutPanel(navigatorKey),
                                style: TextButton.styleFrom(
                                  foregroundColor:
                                      theme.light.colorScheme.onErrorContainer,
                                ),
                                child: Text(t.view),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Expanded(child: child!),
                  ],
                )
              : child!;
          // 兼容尚未迁移到 material_ui 的第三方包 (flutter_markdown 等)
          // ignore: deprecated_member_use
          final Widget content = MaterialUiCompatibilityBridge(
            child: withPersistenceWarning,
          );
          // 临时规避 Windows 引擎无障碍桥崩溃 (flutter/flutter#175041):
          // 开启后关闭本应用的 Windows 无障碍集成, 引擎便不再构建语义树。
          // 代价: 屏幕阅读器无法读取本应用。详见 windows_a11y_compat.dart。
          return maybeExcludeSemantics(
            child: content,
            disabled: globals.disableWindowsA11y,
          );
        },
        locale: language == 'system' || language == 'auto'
            ? null
            : Locale(language),
        localizationsDelegates: [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        localeResolutionCallback: (locale, supportedLocales) => supportedLocales
                .map((e) => e.languageCode)
                .toList()
                .contains(locale!.languageCode)
            ? null
            : const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
      );
    });
  }
}

/// app_links 首次订阅会重放启动 Intent。后续同一 URI 仍是用户主动打开。
VoidCallback listenForMediaIntents(
  Stream<String> events, {
  required String? initialUri,
  required Future<FileItem?> Function(String) resolve,
  required Future<void> Function(FileItem) open,
}) {
  var generation = 0;
  final subscription = events.listen((uri) async {
    final request = ++generation;
    if (request == 1 && uri == initialUri) return;
    try {
      final file = await resolve(uri);
      if (request != generation || file == null) return;
      await open(file);
    } catch (error) {
      logger('Opening external media failed: $error');
    }
  }, onError: (Object error) => logger('Media intent failed: $error'));
  return () {
    generation++;
    unawaited(subscription.cancel());
  };
}

/// 持久化 Banner 上的「查看」：直接打开「关于」面板。
///
/// 以前 Banner 只写「请在设置 → 关于查看原因并恢复」，用户要自己点开设置、
/// 再在长列表里翻到最下面。这里只盖一层 Popup，返回后还停在原页面，播放
/// 状态不受影响（不解绑、不重建播放器）。
void openAboutPanel(GlobalKey<NavigatorState> navigatorKey) {
  navigatorKey.currentState?.push(
    Popup(child: const AboutPanel(), direction: PopupDirection.right),
  );
}
