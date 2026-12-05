import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_zustand/flutter_zustand.dart';
import 'package:iris/globals.dart' as globals;
import 'package:iris/models/file.dart';
import 'package:iris/models/storages/directory_scan.dart';
import 'package:iris/models/storages/storage.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_play_queue_store.dart';
import 'package:iris/store/use_storage_store.dart';
import 'package:iris/utils/files_sort.dart';
import 'package:iris/utils/get_localizations.dart';
import 'package:iris/utils/request_storage_permission.dart';
import 'package:iris/widgets/panel.dart';
import 'package:iris/widgets/popups/storages/files_bottom_bar.dart';
import 'package:iris/widgets/popups/storages/files_list_row.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

/// 文件浏览面板: 列表主体 + 底部工具条 (见 `files_list_row.dart` /
/// `files_bottom_bar.dart`)。
class Files extends HookWidget {
  const Files({super.key, required this.storage});

  final Storage storage;

  @override
  Widget build(BuildContext context) {
    final t = getLocalizations(context);

    final refreshState = useState(false);
    void refresh() => refreshState.value = !refreshState.value;

    // 权限状态要跟着「回到前台」重新读一遍：
    // Android 11+ 的「所有文件访问」只能在系统设置里授予，request() 把用户送到
    // 设置页时就已经返回了，那时状态还是 denied。只在按钮回调里更新 globals
    // 的话，用户授权回来仍会看到"授予权限"，得再点一次才刷新。
    final storagePermissionStatus = useState<PermissionStatus?>(
      globals.storagePermissionStatus,
    );
    final appLifecycle = useAppLifecycleState();
    useEffect(() {
      if (!Platform.isAndroid) return null;
      if (appLifecycle != null && appLifecycle != AppLifecycleState.resumed) {
        return null;
      }
      var alive = true;
      () async {
        final status = await refreshStoragePermissionStatus();
        if (alive) storagePermissionStatus.value = status;
      }();
      return () => alive = false;
    }, [appLifecycle]);

    final sortBy = useAppStore().select(context, (state) => state.sortBy);
    final sortOrder = useAppStore().select(context, (state) => state.sortOrder);
    final folderFirst = useAppStore().select(
      context,
      (state) => state.folderFirst,
    );

    final currentPath = useStorageStore().select(
      context,
      (state) => state.currentPath,
    );

    useEffect(() {
      if (currentPath.isEmpty) {
        useStorageStore().updateCurrentPath(storage.basePath);
      }
      return null;
    }, []);

    final scan = useMemoized(DirectoryScan.new, [
      storage,
      currentPath,
      refreshState.value,
      // 授权返回后面板会保留，必须丢弃无权限时缓存的扫描结果。
      storagePermissionStatus.value,
    ]);
    useEffect(() => scan.cancel, [scan]);
    final getFiles = useMemoized(
      () => storage.getFiles(currentPath, mediaOnly: true, scan: scan),
      [scan],
    );

    final result = useFuture(getFiles, preserveState: false);
    final isLoading = result.connectionState == ConnectionState.waiting;
    final isError = result.error != null;

    final files = useMemoized(
      () => filesSort(
        files: result.data ?? [],
        sortBy: sortBy,
        sortOrder: sortOrder,
        folderFirst: folderFirst,
      ),
      [result.data, sortBy, sortOrder, folderFirst],
    );

    final itemScrollController = useMemoized(() => ItemScrollController(), []);
    final scrollOffsetController = useMemoized(
      () => ScrollOffsetController(),
      [],
    );
    final itemPositionsListener = useMemoized(
      () => ItemPositionsListener.create(),
      [],
    );
    final scrollOffsetListener = useMemoized(
      () => ScrollOffsetListener.create(),
      [],
    );

    void play(List<FileItem> files, int index) async {
      final clickedFile = files[index];
      final List<FileItem> filteredFiles = files
          .where(
            (file) =>
                [ContentType.video, ContentType.audio].contains(file.type),
          )
          .toList();

      final List<PlayQueueItem> playQueue = filteredFiles
          .asMap()
          .entries
          .map((entry) => PlayQueueItem(file: entry.value, index: entry.key))
          .toList();
      final newIndex = filteredFiles.indexOf(clickedFile);

      await useAppStore().updateAutoPlay(true);
      await useAppStore().updateShuffle(false);
      await usePlayQueueStore().update(playQueue: playQueue, index: newIndex);
    }

    void back() {
      if (currentPath.length > storage.basePath.length) {
        useStorageStore().updateCurrentPath(
          currentPath.sublist(0, currentPath.length - 1),
        );
      } else {
        useStorageStore().updateCurrentStorage(null);
        useStorageStore().updateCurrentPath([]);
      }
    }

    /// 列表主体: 依次短路 (权限 → 加载中 → 出错 → 空 → 列表), 避免深层嵌套
    Widget buildFiles() {
      // SAF (content://) 目录走 SafUtil, 不需要「所有文件访问」权限。
      final bool isSafStorage =
          storage is LocalStorage &&
          storage.basePath.isNotEmpty &&
          storage.basePath.first.startsWith('content://');
      final bool needsStoragePermission =
          Platform.isAndroid &&
          storage is LocalStorage &&
          !isSafStorage &&
          storagePermissionStatus.value != PermissionStatus.granted;

      if (needsStoragePermission) {
        return Center(
          child: ElevatedButton(
            onPressed: () async {
              final status = await requestStoragePermission();
              storagePermissionStatus.value = status;
              // 永久拒绝后 request() 不会再弹框, 只能把用户送到系统设置。
              if (status.isPermanentlyDenied || status.isRestricted) {
                await openAppSettings();
              }
              refresh();
            },
            child: Text(t.grant_storage_permission),
          ),
        );
      }
      if (isLoading) {
        return const Center(child: CircularProgressIndicator());
      }
      if (isError) {
        return PanelEmpty(label: t.unable_to_fetch_files);
      }
      if (files.isEmpty) {
        return PanelEmpty(label: t.folder_empty);
      }
      return ScrollablePositionedList.builder(
        itemScrollController: itemScrollController,
        scrollOffsetController: scrollOffsetController,
        itemPositionsListener: itemPositionsListener,
        scrollOffsetListener: scrollOffsetListener,
        itemCount: files.length,
        itemBuilder: (context, index) => FilesListRow(
          file: files[index],
          onAddToPlayQueue: () => usePlayQueueStore().add([files[index]]),
          onTap: () {
            if (files[index].isDir == true && files[index].name.isNotEmpty) {
              useStorageStore().updateCurrentPath([
                ...currentPath,
                files[index].name,
              ]);
            } else {
              if (files[index].type == ContentType.video ||
                  files[index].type == ContentType.audio) {
                play(files, index);
                Navigator.pop(context);
              }
            }
          },
        ),
      );
    }

    return PopScope(
      // Android 返回手势: 在子目录时先返回上一级, 在存储根目录时返回存储列表
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        back();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PanelHeader(
            title: FilesBreadcrumb(storage: storage, currentPath: currentPath),
          ),
          const PanelDivider(),
          Expanded(child: buildFiles()),
          const PanelDivider(),
          FilesBottomBar(
            storage: storage,
            currentPath: currentPath,
            onBack: back,
            onRefresh: refresh,
          ),
        ],
      ),
    );
  }
}
