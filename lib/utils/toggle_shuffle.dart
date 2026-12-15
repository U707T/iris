import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_play_queue_store.dart';
import 'package:iris/models/file.dart';

/// 切换随机播放 (控制栏按钮 / Ctrl + X 共用)。
///
/// - 打开: 立刻**重新洗牌**出一份新的随机顺序 (当前这条排在最前),
///   之后按这份顺序把整个列表播完;
/// - 关闭: 恢复文件本来的顺序 (按队列下标升序)。
///
/// 每次开 / 关都会重新洗牌, 所以反复开关不会回到上一次那份顺序。
Future<void> toggleShuffle({bool? value}) async {
  final appStore = useAppStore();
  final playQueueStore = usePlayQueueStore();
  final next = value ?? !appStore.state.shuffle;
  if (next) {
    await playQueueStore.shuffle();
  } else {
    await playQueueStore.sort();
  }
  await appStore.updateShuffle(next);
}

/// 用一组新条目替换整个播放队列，并按既有口径在替换时关闭随机播放。
///
/// 所有「整份替换队列」的入口（文件选择器、拖放、打开链接、历史、外部
/// Intent、命令行）都走这里，避免有些入口停用随机、有些入口还留着随机
/// 图标，导致下次启动 `useShuffleOnLaunch` 又把它悄悄重洗。
Future<void> replacePlayQueue({
  required List<PlayQueueItem> playQueue,
  required int index,
  bool autoPlay = true,
}) async {
  await useAppStore().updateAutoPlay(autoPlay);
  await useAppStore().updateShuffle(false);
  await usePlayQueueStore().update(playQueue: playQueue, index: index);
}
