import 'dart:async';
import 'dart:io';

import 'package:android_x_storage/android_x_storage.dart';
import 'package:disks_desktop/disks_desktop.dart';
import 'package:drives_windows/drives_windows.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:iris/models/storages/directory_scan.dart';
import 'package:iris/models/storages/storage.dart';
import 'package:iris/models/store/app_state.dart';
import 'package:iris/models/store/play_queue_state.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/utils/background_isolate.dart';
import 'package:iris/utils/files_sort.dart';
import 'package:iris/utils/get_localizations.dart';
import 'package:iris/utils/logger.dart';
import 'package:iris/utils/path_conv.dart';
import 'package:iris/utils/platform.dart';
import 'package:iris/utils/toggle_shuffle.dart';
import 'package:path/path.dart' as p;
import 'package:iris/models/file.dart';
import 'package:iris/utils/check_content_type.dart';
import 'package:saf_util/saf_util.dart';

/// 本地存储发现结果的模块级缓存（见 [discoverLocalStorages]）。
Future<LocalStorageDiscovery>? _localStoragesCache;
DateTime? _localStoragesCachedAt;

/// 成功结果缓存 60 秒：启动路径与三个弹层各调一次，Windows 上每次都要查
/// 全部盘符的卷信息，不可达的网络盘会让调用卡住几十秒。
const Duration _localStoragesCacheTtl = Duration(seconds: 60);

/// 后台枚举的整体上限。超过就放弃本轮（不缓存空结果，下次再试）。
const Duration _localStoragesDiscoveryTimeout = Duration(seconds: 10);

/// 本地存储发现的结果。
///
/// 必须区分「确实没有磁盘」与「这一轮枚举失败 / 超时」：后者 [storages] 为空
/// 只是因为没读到，面板要显示可重试的错误态，而不是「暂无存储」。
class LocalStorageDiscovery {
  const LocalStorageDiscovery({required this.storages, required this.failed});

  final List<LocalStorage> storages;

  /// 枚举超时或抛异常时为 true；此时 [storages] 不代表真实情况。
  final bool failed;
}

/// 只关心存储列表的调用方（封面、收藏跳转）用这个：失败与「真的没有磁盘」
/// 一样得到空列表。需要区分两者的界面请用 [discoverLocalStorages]。
Future<List<LocalStorage>> getLocalStorages(BuildContext context) async {
  final discovery = await discoverLocalStorages(context);
  return discovery.storages;
}

/// 发现运行时可见的本地/网络存储，并保留「失败 / 超时」状态。
///
/// **不能在 UI 线程同步枚举**：Windows 分支在任何 `await` 之前就同步调用
/// `DrivesWindows().getDrives()` 与 `getNetworkShortcuts()`（同步 Win32 FFI），
/// 已映射但当前不可达的网络盘要等网络重定向器超时才返回，首帧会被直接卡住。
/// 现在枚举在后台 isolate 执行并有整体超时，成功结果做模块级缓存；
/// 超时 / 失败（含 Android 三通道只读到一部分）返回 `failed: true` 且不缓存，
/// 下一次打开存储面板会重试。
Future<LocalStorageDiscovery> discoverLocalStorages(BuildContext context) {
  if (!isDesktop && !isAndroid) {
    return Future.value(
      const LocalStorageDiscovery(storages: [], failed: false),
    );
  }

  final cached = _localStoragesCache;
  final cachedAt = _localStoragesCachedAt;
  if (cached != null &&
      cachedAt != null &&
      DateTime.now().difference(cachedAt) < _localStoragesCacheTtl) {
    return cached;
  }

  final t = getLocalizations(context);
  late final Future<LocalStorageDiscovery> future;

  // 只清自己这一份：并发调用时后到的失败不能把别人的成功缓存清掉。
  void dropFailedCache() {
    if (identical(_localStoragesCache, future)) {
      _localStoragesCache = null;
      _localStoragesCachedAt = null;
    }
  }

  future =
      _discoverLocalStorages(
        networkStorageLabel: t.network_storage,
        localStorageLabel: t.local_storage,
        usbStorageLabel: t.usb_storage,
      ).then(
        (discovery) {
          if (discovery != null) {
            // 只读到一部分（有通道报错）同样不算"成功结果"，别缓存一分钟。
            if (discovery.failed) dropFailedCache();
            return discovery;
          }
          // 整轮超时 / 失败：清掉缓存让下一次调用重试，而不是把失败缓存一分钟。
          dropFailedCache();
          return const LocalStorageDiscovery(storages: [], failed: true);
        },
        // 非 Windows 桌面的 `DisksRepository().query` 失败也不能把异常抛给界面。
        onError: (Object error) {
          logger('Error discovering local storages: $error');
          dropFailedCache();
          return const LocalStorageDiscovery(storages: [], failed: true);
        },
      );
  _localStoragesCache = future;
  _localStoragesCachedAt = DateTime.now();
  return future;
}

/// 返回 null 表示后台枚举整轮超时 / 失败（调用方不要缓存这个结果）。
///
/// 只读到一部分时（Android 三个通道里有的报错）仍返回已取到的存储，但
/// `failed: true`，让界面知道这一轮没读全。
Future<LocalStorageDiscovery?> _discoverLocalStorages({
  required String networkStorageLabel,
  required String localStorageLabel,
  required String usbStorageLabel,
}) async {
  if (isDesktop) {
    if (isWindows) {
      final storages = await runInBackground(
        () => discoverWindowsLocalStorages(
          networkStorageLabel: networkStorageLabel,
          localStorageLabel: localStorageLabel,
        ),
        timeout: _localStoragesDiscoveryTimeout,
      );
      // null = 后台任务抛异常或被超时杀掉：整轮没读到。
      if (storages == null) return null;
      return LocalStorageDiscovery(storages: storages, failed: false);
    }

    final repository = DisksRepository();
    // 抛异常由调用方的 onError 统一标 failed（Linux 上查询失败也走这条）。
    final disks = await repository.query;
    final storages = <LocalStorage>[];
    for (var disk in disks) {
      for (var mountpoint in disk.mountpoints) {
        storages.add(
          LocalStorage(
            type: StorageType.internal,
            name:
                '$localStorageLabel (${mountpoint.path.replaceAll('\\', '')})',
            basePath: [mountpoint.path.replaceAll('\\', '')],
          ),
        );
      }
    }
    return LocalStorageDiscovery(storages: storages, failed: false);
  } else if (isAndroid) {
    final androidXStorage = AndroidXStorage();
    // 三个通道各自失败时仍然返回已取到的存储，但必须记住「这一轮没读全」：
    // 全部失败时如果只返回空列表，面板又会渲染成「暂无存储」。
    var failed = false;
    final external = await androidXStorage
        .getExternalStorageDirectory()
        .catchError((error) {
          logger('Error getting external storage: $error');
          failed = true;
          return null;
        });
    final sdcard = await androidXStorage.getSDCardStorageDirectory().catchError(
      (error) {
        // 无 SD 卡的设备会以 SDCardNotFound 报错；这是正常的“没有该存储”，
        // 不是枚举失败，不能污染 discovery.failed 或让发现缓存永不生效。
        if (!error.toString().contains('SDCardNotFound')) {
          logger('Error getting SD card: $error');
          failed = true;
        }
        return null;
      },
    );
    final usbs = await androidXStorage.getUSBStorageDirectories().catchError((
      error,
    ) {
      logger('Error getting USB storages: $error');
      failed = true;
      return <String?>[];
    });

    final storages = <LocalStorage>[];

    if (external != null) {
      storages.add(
        LocalStorage(
          type: StorageType.internal,
          name: localStorageLabel,
          basePath: [external],
        ),
      );
    }

    if (sdcard != null) {
      storages.add(
        LocalStorage(
          type: StorageType.sdcard,
          name: 'SD Card',
          basePath: [sdcard],
        ),
      );
    }

    for (var usb in usbs) {
      if (usb != null) {
        storages.add(
          LocalStorage(
            type: StorageType.usb,
            name: usbStorageLabel,
            basePath: [usb],
          ),
        );
      }
    }

    return LocalStorageDiscovery(storages: storages, failed: failed);
  }
  return const LocalStorageDiscovery(storages: [], failed: false);
}

/// 供后台 isolate 调用：**不能**碰 BuildContext / 平台通道，
/// 只用同步 Win32 FFI（FFI 在后台 isolate 可用）。
List<LocalStorage> discoverWindowsLocalStorages({
  required String networkStorageLabel,
  required String localStorageLabel,
}) {
  final storages = <LocalStorage>[];
  final drivesWindows = DrivesWindows();
  final drives = drivesWindows.getDrives();
  final networkShortcuts = drivesWindows.getNetworkShortcuts();

  for (final drive in drives) {
    if (drive.type == DriveType.noRootDirectory) continue;

    final type = drive.type == DriveType.network
        ? StorageType.network
        : StorageType.internal;
    final name = drive.volumeLabel != null
        ? '${drive.volumeLabel} (${drive.name})'
        : '${drive.type == DriveType.network ? networkStorageLabel : localStorageLabel} (${drive.name})';
    final root = drive.root.replaceAll('\\', '');

    storages.add(LocalStorage(type: type, name: name, basePath: [root]));
  }

  for (final shortcut in networkShortcuts) {
    if (shortcut.target == null) continue;
    storages.add(
      LocalStorage(
        type: StorageType.network,
        name: shortcut.name,
        basePath: [shortcut.target!],
      ),
    );
  }

  return storages;
}

/// 供后台 isolate 调用的目录扫描请求。
class _LocalPlayQueueScan {
  const _LocalPlayQueueScan({
    required this.filePath,
    required this.sortBy,
    required this.sortOrder,
    required this.folderFirst,
  });

  final String filePath;
  final SortBy sortBy;
  final SortOrder sortOrder;
  final bool folderFirst;
}

/// 目录回扫的整体上限：网络盘休眠时同步目录列举可能几分钟不返回。
const Duration _localPlayQueueScanTimeout = Duration(seconds: 4);

Future<PlayQueueState?> getLocalPlayQueue(String filePath) async {
  // 相对路径（终端里 `iris movie.mp4`）先解析成绝对路径:
  // 否则 dirPath 为空, Directory('') 不存在 -> 队列为空 -> 什么都不播。
  final resolvedPath = p.normalize(p.absolute(filePath));
  final type = checkContentType(resolvedPath);

  if (type != ContentType.video && type != ContentType.audio) {
    return null;
  }

  final appState = useAppStore().state;
  final scanned = await runInBackground(
    () => _scanLocalPlayQueue(
      _LocalPlayQueueScan(
        filePath: resolvedPath,
        sortBy: appState.sortBy,
        sortOrder: appState.sortOrder,
        folderFirst: appState.folderFirst,
      ),
    ),
    timeout: _localPlayQueueScanTimeout,
  );

  // 目录回扫超时（休眠的网络盘 / 拔掉的外置盘仍留在盘符表里）：先把目标
  // 文件本身入队，保证"双击文件打开"能开始播放，而不是停在空播放页。
  return scanned ?? singleFilePlayQueue(resolvedPath, type);
}

/// 供后台 isolate 调用：目录枚举 + 排序 + 选中目标文件。**不碰**全局 store。
Future<PlayQueueState?> _scanLocalPlayQueue(_LocalPlayQueueScan request) async {
  final convedPath = pathConv(request.filePath);
  final dirPath = convedPath.sublist(0, convedPath.length - 1);
  final files = await LocalStorage(
    type: StorageType.internal,
    name: convedPath.last,
    basePath: dirPath,
  ).getFiles(dirPath, mediaOnly: true);
  final List<FileItem> sortedFiles = filesSort(
    files: files,
    // 跟文件浏览器用同一套排序: 否则"按修改时间/大小"排序的目录,
    // 从 picker / 拖放 / 命令行打开后, 下一条会按文件名跳。
    sortBy: request.sortBy,
    sortOrder: request.sortOrder,
    folderFirst: request.folderFirst,
  );
  final List<FileItem> filteredFiles = sortedFiles
      .where(
        (file) => [ContentType.video, ContentType.audio].contains(file.type),
      )
      .toList();

  final List<PlayQueueItem> playQueue = filteredFiles
      .asMap()
      .entries
      .map((entry) => PlayQueueItem(file: entry.value, index: entry.key))
      .toList();

  var clickedIndex = filteredFiles.indexWhere(
    (file) => file.uri == request.filePath,
  );
  if (clickedIndex < 0 && Platform.isWindows) {
    clickedIndex = filteredFiles.indexWhere(
      (file) => p.windows.equals(file.uri, request.filePath),
    );
  }
  // 文件已移动、扫描结果不完整时，不能把目录第一条当作用户的选择。
  if (clickedIndex < 0) return null;
  return PlayQueueState(playQueue: playQueue, currentIndex: clickedIndex);
}

/// 目录回扫不可用时的降级队列：只把目标文件本身入队。
@visibleForTesting
PlayQueueState singleFilePlayQueue(String filePath, ContentType type) {
  final segments = pathConv(filePath);
  return PlayQueueState(
    playQueue: [
      PlayQueueItem(
        file: FileItem(
          storageId: localStorageId,
          storageType: StorageType.internal,
          name: segments.isEmpty ? filePath : segments.last,
          uri: filePath,
          path: segments,
          type: type,
        ),
        index: 0,
      ),
    ],
    currentIndex: 0,
  );
}

Future<void> pickLocalFile() async {
  final files = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: [...Formats.video, ...Formats.audio],
  );

  final filePath = files.isEmpty ? null : files.first.path;

  if (filePath != null) {
    final playQueue = await getLocalPlayQueue(filePath);

    if (playQueue == null || playQueue.playQueue.isEmpty) return;

    await replacePlayQueue(
      playQueue: playQueue.playQueue,
      index: playQueue.currentIndex,
    );
  }
}

// 旧收藏和盘符列表使用裸盘符。Windows 的 D: 指向该盘的当前工作目录。
String localDirectoryPath(List<String> path) {
  if (path.isNotEmpty && RegExp(r'^[A-Za-z]:$').hasMatch(path.first)) {
    return p.windows.joinAll(['${path.first}\\', ...path.skip(1)]);
  }
  return p.joinAll(path);
}

Future<List<FileItem>> getLocalFiles(
  LocalStorage storage,
  List<String> path, {
  bool mediaOnly = false,
  DirectoryScan? scan,
}) async {
  if (scan?.isCancelled == true) return [];
  final directoryPath = localDirectoryPath(path);
  final directory = Directory(directoryPath);
  final exists = await directory.exists();
  if (scan?.isCancelled == true) return [];
  if (!exists) {
    logger('Directory does not exist at $directoryPath');
    throw FileSystemException('Directory does not exist', directoryPath);
  }

  return scanLocalDirectoryEntries(
    storage,
    path,
    directory.list(),
    mediaOnly: mediaOnly,
    scan: scan,
  );
}

Future<List<FileItem>> scanLocalDirectoryEntries(
  LocalStorage storage,
  List<String> path,
  Stream<FileSystemEntity> entries, {
  bool mediaOnly = false,
  DirectoryScan? scan,
}) async {
  if (scan?.isCancelled == true) return [];

  Future<FileItem?> toItem(
    FileSystemEntity entity,
    String name,
    bool isDir,
    ContentType type,
  ) async {
    try {
      // 单个条目读不到时仍显示其余条目。
      final stat = await entity.stat();
      return FileItem(
        storageId: storage.id,
        storageType: storage.type,
        name: name,
        uri: entity.path,
        path: [...path, name],
        isDir: isDir,
        size: isDir ? 0 : stat.size,
        lastModified: stat.modified,
        type: type,
      );
    } catch (e) {
      logger('Skipping unreadable directory entry ${entity.path}: $e');
      return null;
    }
  }

  const batchSize = 16;
  final fileItems = <FileItem>[];
  final batch = <Future<FileItem?>>[];
  final iterator = StreamIterator(entries);
  final unregister = scan?.onCancel(() {
    unawaited(
      iterator.cancel().catchError((Object error) {
        logger('Unable to cancel directory enumeration: $error');
      }),
    );
  });
  try {
    while (scan?.isCancelled != true && await iterator.moveNext()) {
      if (scan?.isCancelled == true) break;
      final entry = iterator.current;
      final name = p.basename(entry.path);
      final isDir = entry is Directory;
      final type = isDir ? ContentType.other : checkContentType(name);
      if (mediaOnly &&
          !isDir &&
          type != ContentType.video &&
          type != ContentType.audio) {
        continue;
      }
      batch.add(toItem(entry, name, isDir, type));
      if (batch.length == batchSize) {
        fileItems.addAll((await Future.wait(batch)).whereType<FileItem>());
        batch.clear();
      }
    }
    if (scan?.isCancelled == true) return [];
    fileItems.addAll((await Future.wait(batch)).whereType<FileItem>());
    return scan?.isCancelled == true ? [] : fileItems;
  } finally {
    unregister?.call();
    await iterator.cancel();
  }
}

Future<void> pickContentFile() async {
  final file = await SafUtil().pickFile(mimeTypes: ['video/*', 'audio/*']);
  if (file != null) {
    await replacePlayQueue(
      playQueue: [
        PlayQueueItem(
          // 类型从名字推: 系统选择器可以选音频, 不能默认按视频处理
          file: fileItemFromUri(file.uri, name: file.name, size: file.length),
          index: 0,
        ),
      ],
      index: 0,
    );
  }
}

Future<List<FileItem>> getContentFiles(
  String uri, {
  LocalStorage? storage,
  StorageType? storageType,
  bool mediaOnly = false,
  DirectoryScan? scan,
}) async {
  if (scan?.isCancelled == true) return [];
  // SafUtil.list uses a single platform-channel call with no abort API.
  final files = await SafUtil().list(uri);
  if (scan?.isCancelled == true) return [];

  final fileItems = <FileItem>[];
  for (final file in files) {
    final type = file.isDir ? ContentType.other : checkContentType(file.name);
    if (mediaOnly &&
        !file.isDir &&
        type != ContentType.video &&
        type != ContentType.audio) {
      continue;
    }
    fileItems.add(
      FileItem(
        storageId: storage?.id ?? '',
        storageType: storageType ?? storage?.type ?? StorageType.none,
        name: file.name,
        uri: file.uri,
        path: [uri, file.name],
        isDir: file.isDir,
        size: file.isDir ? 0 : file.length,
        lastModified: DateTime.fromMillisecondsSinceEpoch(file.lastModified),
        type: type,
      ),
    );
  }

  return fileItems;
}
