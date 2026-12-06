import 'package:material_ui/material_ui.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

part 'app_state.freezed.dart';
part 'app_state.g.dart';

enum Repeat {
  none,
  all,
  one,
}

enum SortBy {
  name,
  size,
  lastModified,
}

enum SortOrder {
  asc,
  desc,
}

enum ScreenOrientation {
  device,
  landscape,
  portrait,
}

/// 画面旋转角度
enum VideoRotation {
  none,
  rotate90,
  rotate180,
  rotate270,
}

@freezed
abstract class AppState with _$AppState {
  const factory AppState({
    @Default(false) bool autoPlay,
    @Default(false) bool shuffle,
    @Default(Repeat.none) Repeat repeat,
    @Default(BoxFit.contain) BoxFit fit,
    @Default(1) double rate,
    @Default(80) int volume,
    @Default(false) bool isMuted,
    @Default(ThemeMode.system) ThemeMode themeMode,
    @Default('system') String language,
    @Default(false) bool autoCheckUpdate,
    @Default(false) bool autoResize,
    @Default(true) bool alwaysPlayFromBeginning,
    @Default(true) bool autoHideControls,
    @Default(5) int controlHideDelaySeconds,
    @Default(SortBy.name) SortBy sortBy,
    @Default(SortOrder.asc) SortOrder sortOrder,
    @Default(true) bool folderFirst,
    @Default(ScreenOrientation.device) ScreenOrientation orientation,
    @Default(2.0) double longPressSpeed,
    @Default(1.0) double zoom,
    @Default(true) bool rememberWindowSize,
    List<double>? windowBounds,
    @Default(false) bool windowMaximized,
    @Default(5) int seekStepSeconds,
    @Default(10) int seekStepLargeSeconds,
    @Default(true) bool pureBlackTheme,
    @Default(false) bool pictureInPicture,

    /// 回放音量均衡（libmpv `replaygain=track`）。只对带 ReplayGain 标签的
    /// 音频生效，无标签文件的播放行为不变。
    @Default(false) bool replayGain,

    /// 桌面画中画小窗的位置与尺寸（left / top / width / height，逻辑像素）。
    /// 必须与 [windowBounds] 分开存：共用一份的话「退出小窗后主窗口变成
    /// 420dp」，下次启动也会以一块小窗开场。
    List<double>? pipBounds,
  }) = _AppState;

  factory AppState.fromJson(Map<String, dynamic> json) =>
      _$AppStateFromJson(json);
}
