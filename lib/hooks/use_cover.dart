import 'package:collection/collection.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_zustand/flutter_zustand.dart';
import 'package:iris/models/file.dart';
import 'package:iris/models/storages/local.dart';
import 'package:iris/models/storages/storage.dart';
import 'package:iris/store/use_play_queue_store.dart';
import 'package:iris/store/use_storage_store.dart';
import 'package:iris/utils/logger.dart';

FileItem? useCover() {
  final context = useContext();

  final playQueue = usePlayQueueStore().select(
    context,
    (state) => state.playQueue,
  );
  final currentIndex = usePlayQueueStore().select(
    context,
    (state) => state.currentIndex,
  );

  final FileItem? file = useMemoized(() {
    final index = playQueue.indexWhere(
      (element) => element.index == currentIndex,
    );
    return playQueue.isEmpty || index < 0 ? null : playQueue[index].file;
  }, [playQueue, currentIndex]);

  final storages = useStorageStore().select(context, (state) => state.storages);

  // 封面只需要在"音频 + 它的存储不在已配置存储里"时才查运行时发现的本地磁盘。
  final bool needsLocalStorages =
      file != null &&
      file.type == ContentType.audio &&
      !storages.any((storage) => storage.id == file.storageId);

  final localStoragesFuture = useMemoized(() async {
    // 启动时不要碰本地存储发现：Windows 上它是同步 Win32 FFI（不可达网络盘
    // 会卡几十秒），而视频/无选中文件时根本用不到封面。只有"音频 + 存储不在
    // 已配置列表里"才需要运行时发现的本地/网络存储。
    if (!needsLocalStorages) return const <LocalStorage>[];
    try {
      return await getLocalStorages(context);
    } catch (e) {
      logger('Error discovering local storages for cover: $e');
      return const <LocalStorage>[];
    }
  }, [needsLocalStorages]);
  final localStorages = useFuture(localStoragesFuture).data ?? [];

  final Storage? storage = useMemoized(
    () => file == null
        ? null
        : [
            ...localStorages,
            ...storages,
          ].firstWhereOrNull((storage) => storage.id == file.storageId),
    [file, localStorages, storages],
  );

  final cover = useState<FileItem?>(null);

  useEffect(() {
    var alive = true;

    () async {
      if (storage == null || file == null || file.type != ContentType.audio) {
        if (alive) cover.value = null;
        return;
      }

      final dir = file.path.isEmpty
          ? <String>[]
          : ([...file.path]..removeLast());

      List<FileItem> files;
      try {
        files = await storage.getFiles(dir);
      } catch (e) {
        logger('Error getting cover files: $e');
        if (alive) cover.value = null;
        return;
      }
      if (!alive) return;

      final images = files
          .where((file) => file.type == ContentType.image)
          .toList();

      cover.value =
          images.firstWhereOrNull(
            (image) => image.name.split('.').first.toLowerCase() == 'cover',
          ) ??
          images.firstWhereOrNull(
            (image) =>
                image.name.toLowerCase().startsWith('cover') ||
                image.name.toLowerCase().startsWith('folder'),
          ) ??
          images.firstOrNull;
    }();

    return () => alive = false;
  }, [storage, file]);

  return cover.value;
}
