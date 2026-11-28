import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:iris/globals.dart';
import 'package:iris/models/player.dart';
import 'package:iris/models/storages/local.dart';
import 'package:iris/widgets/popups/history.dart';
import 'package:iris/widgets/popups/play_queue.dart';
import 'package:iris/widgets/popups/track/track_panel.dart';
import 'package:iris/widgets/popups/settings/settings.dart';
import 'package:iris/widgets/popups/storages/storages.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/store/use_play_queue_store.dart';
import 'package:iris/store/use_player_ui_store.dart';
import 'package:iris/utils/exit_app.dart';
import 'package:iris/utils/picture_in_picture.dart';
import 'package:iris/utils/platform.dart';
import 'package:iris/utils/short_video.dart';
import 'package:iris/utils/take_screenshot.dart';
import 'package:iris/utils/toggle_shuffle.dart';
import 'package:iris/utils/volume_steps.dart';
import 'package:iris/widgets/dialogs/show_shortcuts_dialog.dart';
import 'package:iris/widgets/bottom_sheets/show_open_link_bottom_sheet.dart';
import 'package:iris/widgets/dialogs/show_open_link_dialog.dart';
import 'package:iris/widgets/popup.dart';
import 'package:provider/provider.dart';

typedef KeyboardEvent = void Function(KeyEvent event);

KeyboardEvent useKeyboard({
  required void Function() showControl,
  required Future<void> Function(Future<void>) showControlForHover,
  required void Function() showProgress,
}) {
  final context = useContext();

  void onKeyEvent(KeyEvent event) async {
    final player = context.read<MediaPlayer>();

    if (event.runtimeType == KeyDownEvent) {
      if (HardwareKeyboard.instance.isAltPressed) {
        switch (event.logicalKey) {
          // 退出
          case LogicalKeyboardKey.keyX:
            showControl();
            await exitApp(player);
        }
        return;
      }

      if (HardwareKeyboard.instance.isControlPressed) {
        switch (event.logicalKey) {
          // 截图
          case LogicalKeyboardKey.keyS:
            showControl();
            await takeScreenshot(context, player);
            break;
          // 旋转画面
          case LogicalKeyboardKey.keyT:
            showControl();
            usePlayerUiStore().cycleRotation();
            break;
          // 播放统计
          case LogicalKeyboardKey.keyI:
            showControl();
            usePlayerUiStore().toggleIsShowStats();
            break;
          // 上一个
          case LogicalKeyboardKey.arrowLeft:
            showControl();
            if (usePlayerUiStore().state.isShortVideoMode) {
              moveShortVideoBy(-1);
            } else {
              usePlayQueueStore().previous();
            }
            break;
          // 下一个
          case LogicalKeyboardKey.arrowRight:
            showControl();
            if (usePlayerUiStore().state.isShortVideoMode) {
              moveShortVideoBy(1);
            } else {
              usePlayQueueStore().next();
            }
            break;
          // 设置
          case LogicalKeyboardKey.keyP:
            showControlForHover(
              showPopup(
                context: context,
                child: const Settings(),
                direction: PopupDirection.right,
              ),
            );
            break;
          // 打开文件
          case LogicalKeyboardKey.keyO:
            showControl();
            await pickLocalFile();
            showControl();
            break;
          // 随机
          case LogicalKeyboardKey.keyX:
            showControl();
            await toggleShuffle();
            break;
          // 循环
          case LogicalKeyboardKey.keyR:
            showControl();
            useAppStore().toggleRepeat();
            break;          // 视频缩放
          case LogicalKeyboardKey.keyV:
            showControl();
            useAppStore().toggleFit();
            break;
          // 历史
          case LogicalKeyboardKey.keyH:
            showControlForHover(
              showPopup(
                context: context,
                child: const History(),
                direction: PopupDirection.right,
              ),
            );
            break;
          // 打开链接
          case LogicalKeyboardKey.keyL:
            showControl();
            isDesktop
                ? await showOpenLinkDialog(context)
                : await showOpenLinkBottomSheet(context);
            showControl();
            break;
          // 关闭当前播放媒体文件
          case LogicalKeyboardKey.keyC:
            showControl();
            useAppStore().updateAutoPlay(false);
            player.pause();
            usePlayQueueStore().updateCurrentIndex(-1);
            break;
          // 静音
          case LogicalKeyboardKey.keyM:
            showControl();
            useAppStore().toggleMute();
            break;
          default:
            break;
        }
        return;
      }

      final playerUiState = usePlayerUiStore().state;
      switch (event.logicalKey) {
        // 播放 | 暂停
        case LogicalKeyboardKey.space:
        case LogicalKeyboardKey.mediaPlayPause:
          showControl();
          if (usePlayerUiStore().state.isShortVideoMode) {
            // 短视频模式内不影响自动播放 (划到下一条仍自动播放)
            if (player.isPlaying) {
              player.pause();
            } else {
              player.play();
            }
          } else if (player.isPlaying) {
            useAppStore().updateAutoPlay(false);
            player.pause();
          } else {
            useAppStore().updateAutoPlay(true);
            player.play();
          }
          break;
        // 上一个
        case LogicalKeyboardKey.mediaTrackPrevious:
          if (usePlayerUiStore().state.isShortVideoMode) {
            moveShortVideoBy(-1);
          } else {
            usePlayQueueStore().previous();
          }
          showControl();
          break;
        // 下一个
        case LogicalKeyboardKey.mediaTrackNext:
          if (usePlayerUiStore().state.isShortVideoMode) {
            moveShortVideoBy(1);
          } else {
            usePlayQueueStore().next();
          }
          showControl();
          break;
        // 存储
        case LogicalKeyboardKey.keyF:
          showControlForHover(
            showPopup(
              context: context,
              child: const Storages(),
              direction: PopupDirection.right,
            ),
          );
          break;
        // 播放队列
        case LogicalKeyboardKey.keyP:
          showControlForHover(
            showPopup(
              context: context,
              child: const PlayQueue(),
              direction: PopupDirection.right,
            ),
          );
          break;
        // 字幕和音轨
        case LogicalKeyboardKey.keyS:
          showControlForHover(
            showPopup(
              context: context,
              child: Provider<MediaPlayer>.value(
                value: context.read<MediaPlayer>(),
                child: const TrackPanel(),
              ),
              direction: PopupDirection.right,
            ),
          );
          break;
        // 退出画中画 / 退出全屏 / 退出短视频模式
        case LogicalKeyboardKey.escape:
          if (usePlayerUiStore().state.isPictureInPicture) {
            await PictureInPicture.exit();
          } else if (usePlayerUiStore().state.isShortVideoMode) {
            exitShortVideoMode();
          } else if (isDesktop && playerUiState.isFullScreen) {
            usePlayerUiStore().updateFullScreen(false);
          }
          break;
        // 全屏
        case LogicalKeyboardKey.enter:
        case LogicalKeyboardKey.f11:
          if (isDesktop) {
            usePlayerUiStore().updateFullScreen(!playerUiState.isFullScreen);
          }
          break;
        case LogicalKeyboardKey.tab:
          // 只唤出控制栏, 不接管焦点遍历 —— Tab 仍是系统的焦点键,
          // 「更多」菜单请用 Shift + ? 旁边的菜单键 / 右键 (contextMenu)。
          showControl();
          break;
        // 快捷键参考面板
        case LogicalKeyboardKey.slash:
          if (HardwareKeyboard.instance.isShiftPressed) {
            showControl();
            showControlForHover(showShortcutsDialog(context));
          }
          break;
        case LogicalKeyboardKey.f10:
          showControl();
          await usePlayerUiStore().toggleIsAlwaysOnTop();
          break;
        case LogicalKeyboardKey.equal:
          await player.stepForward();
          break;
        case LogicalKeyboardKey.minus:
          await player.stepBackward();
          break;
        case LogicalKeyboardKey.contextMenu:
          showControl();
          openMoreMenu?.call();
          break;
        default:
          break;
      }
    }

    if (event.runtimeType == KeyDownEvent ||
        event.runtimeType == KeyRepeatEvent) {
      final appState = useAppStore().state;
      // 桌面端没有"按住音量键"那种连续手势: 方向键一次 5%（Shift 微调 1%），
      // 否则从 0 到 100 要按一百下。手机保持 1%。
      final int volumeStep = isDesktop
          ? (HardwareKeyboard.instance.isShiftPressed
                ? kFineVolumeKeyStep
                : kDesktopVolumeKeyStep)
          : kDefaultVolumeKeyStep;
      switch (event.logicalKey) {
        // 快退
        case LogicalKeyboardKey.arrowLeft:
          if (usePlayerUiStore().state.isShowControl) {
            showControl();
          } else {
            showProgress();
          }
          player.backward(
            HardwareKeyboard.instance.isShiftPressed
                ? appState.seekStepLargeSeconds
                : appState.seekStepSeconds,
          );
          break;
        // 快进
        case LogicalKeyboardKey.arrowRight:
          if (usePlayerUiStore().state.isShowControl) {
            showControl();
          } else {
            showProgress();
          }
          player.forward(
            HardwareKeyboard.instance.isShiftPressed
                ? appState.seekStepLargeSeconds
                : appState.seekStepSeconds,
          );
          break;
        // 提升音量 / 短视频模式: 上一条
        case LogicalKeyboardKey.arrowUp:
          if (usePlayerUiStore().state.isShortVideoMode) {
            if (event.runtimeType == KeyDownEvent) moveShortVideoBy(-1);
          } else {
            showControl();
            // 连按 (KeyRepeat) 只在内存里变化, 松开时统一落盘 (见下方 KeyUp),
            // 避免按住方向键时每几十毫秒写一次安全存储
            await useAppStore().updateVolume(
              useAppStore().state.volume + volumeStep,
              persist: event.runtimeType == KeyDownEvent,
            );
          }
          break;
        // 降低音量 / 短视频模式: 下一条
        case LogicalKeyboardKey.arrowDown:
          if (usePlayerUiStore().state.isShortVideoMode) {
            if (event.runtimeType == KeyDownEvent) moveShortVideoBy(1);
          } else {
            showControl();
            await useAppStore().updateVolume(
              useAppStore().state.volume - volumeStep,
              persist: event.runtimeType == KeyDownEvent,
            );
          }
          break;
        default:
          break;
      }
    }

    if (event.runtimeType == KeyUpEvent) {
      // 方向键调音量: 松开时把最终值落盘
      switch (event.logicalKey) {
        case LogicalKeyboardKey.arrowUp:
        case LogicalKeyboardKey.arrowDown:
          if (!usePlayerUiStore().state.isShortVideoMode) {
            await useAppStore().updateVolume(useAppStore().state.volume);
          }
          break;
        default:
          break;
      }
    }
  }

  return onKeyEvent;
}
