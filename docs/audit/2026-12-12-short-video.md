# 2026-12-12 桌面短视频模式审计与修复

基线：`main` @ `d17bea0`（v2.9.1+58，上游 `U707T/iris`）。范围：Windows 桌面端短视频模式的
「视频加载错误 + 闪退」。约束：只做代码层审计与静态/单测验证，不在本机构建或运行安装包。

## 一、结论

用户报告的两个现象对应两条独立缺陷，都在短视频这条播放链路上：

| 现象 | 根因 | 位置 |
|---|---|---|
| 播放中整窗消失（`0xC0000409` / BEX64） | `media_kit_video` 2.0.1 的 Windows 纹理 id 与 map 发布顺序竞态，`unordered_map::at()` 未命中抛 `std::out_of_range`，穿过 `noexcept` → `abort()` → `__fastfail(7)` | 依赖包 `windows/video_output.cc` |
| 「视频加载错误」 | 槽位对后端 `error` 流一律 `token++` 作废当前 open 并显示错误卡片；mpv 的日志级 error 包含解码器/音频设备告警，正常播放也会被判成加载失败 | `lib/pages/player/short_video/short_video_pool.dart:424-436` |

另外发现两处同链路问题（一并修复）：

3. 短视频 `open()` 没有超时，网络源卡在握手上时槽位一直 `_busy`/`initializing`，当前项与预载
   一起卡死，界面只剩转圈（主播放界面有 15s/30s 超时，短视频没有）。
4. 错误卡片只有「无法播放」一行，缺少原因与「播放中断 / 无法播放」的区分（主界面已有）。

## 二、崩溃：为什么短视频比普通播放更容易踩到

`media_kit_video` 2.0.1 的 `VideoOutput::Resize()` 先 `texture_id_ = RegisterTexture(...)`，再把
描述符 `emplace` 进 `textures_` / `pixel_buffer_textures_`；`~VideoOutput()` 则先清 map、
后清 `texture_id_`。光栅线程在中间任何时刻弹外部纹理，都会看到「非零 id 但 map 里没有」，
`unordered_map::at()` 抛 `std::out_of_range`。该异常发生在引擎的 `noexcept` 回调里，直接被
`std::terminate` 转成 `abort()`。

纹理重建发生在**分辨率变化**时（`CheckAndResize()`）。短视频池同时保活三个播放器，每条视频
分辨率不同（竖屏 1080×1920、横屏 1920×1080 混排）就会频繁重建；快速划动时还会复用槽位、
先 `stop()` 再 `open()`。普通播放一条视频通常只建一次纹理，所以短视频的命中率高一个量级。

上游 issue `media-kit/media-kit#1484` 仍开着，最新发布版仍是 2.0.1（`pub.dev` API 核实），
没有可升级的修复版本。

## 三、修复

### 1. 纹理竞态（`third_party/media_kit_video`）

`media_kit_video` 2.0.1 的本地副本，只改 `windows/video_output.cc`，每处改动标 `[iris patch]`：

- `Resize()`：先在锁内撤下旧 id，等新描述符进了 map 再发布新 id；
- `~VideoOutput()`：先在锁内把 `texture_id_` 清 0，再注销纹理 / 清 map；
- `Render()`、`CheckAndResize()`、两个填充回调：`find()` 取代 `at()`，缺条目返回空描述符
  （少画一帧）而不是抛异常；S/W（像素缓冲）路径同样处理。

`pubspec.yaml` 用 `dependency_overrides` 指向本地副本，`analysis_options.yaml` 排除
`third_party/**`。补丁说明与移除步骤见 `third_party/media_kit_video/PATCH.md`。

### 2. 错误分型（`short_video_pool.dart`）

槽位新增 `errorDetail`（原始对象）与 `errorIsRuntime`（运行期标记），`error` 流按三种情况处理：

| 情况 | 判定 | 行为 |
|---|---|---|
| 正在播放 | `player.state.playing == true` | 只记日志：画面/声音没断，不能盖错误卡片、不能作废 open |
| 播放后中断 | `slot.played == true` | 保留媒体与进度，卡片「播放中断」，重试只续播 |
| 装载失败 | 从未播放 | `token++` 作废本次 open，卡片「无法播放」+ 原因，重试重新装载 |
| 卸载中报错 | `_stopping` / `_pendingStop` | 忽略：属于正在卸载的旧媒体 |

重试路径（`short_video_player.dart` 的 `play()`）：运行期中断 → `clearError()` + 续播；装载失败
→ `reopen()`。装载失败时页面仍用黑布遮住旧画面，运行期中断则保留最后一帧（错误卡片叠在上面）。

### 3. `open` 超时

与主界面同口径：本地 15 秒、`http(s)` 30 秒（`use_player_engine.dart` 的常量），超时按装载期
失败显示「超时」原因并可重试。

### 4. 关窗闪退（同批修复，独立缺陷）

`windows/runner` 里 `~FlutterViewController` 的 `DestroyWindow` 会同步把 `WM_PARENTNOTIFY`
派发回本窗口 `MessageHandler`，此时 `flutter_controller_` 仍非空而控制器 `view_` 已置空 →
`flutter_windows.dll` 读 `[NULL+0x10]`（`0xC0000005` → `0xC000041D`）。改为 `release()` 先摘指针
再销毁控制器，`WM_FONTCHANGE` 补空指针判断，`DefWindowProc` 用实参 `hwnd`。

## 四、验证

已做（代码层）：

- `flutter analyze --no-pub`：0 issue；
- 短视频相关单测（`short_video_pool_lifecycle/scheduler/page/wheel` 等）全过；新增
  「播放中报错只记日志」「播放后中断保留媒体」「重试清空运行期错误」用例；
- 全量 `flutter test`：417 项通过，2 项失败在 `tearDownAll` 删除临时目录
  （`PathAccessException: 另一个程序正在使用此文件`）。同样两条在**未改动的 main** 上复现，
  属本机 Windows 文件锁环境问题，与本次改动无关；CI（ubuntu）不受影响。

未做（需真机 / 真实构建验收，不在本次范围）：

- Windows 实机连续切换不同分辨率视频、快速划动、退出/重进短视频模式的长时间稳定性；
- 网络源（WebDAV / 直链）握手挂起时的超时表现；
- 关窗流程的实际表现（启动/退出各 10 次）。
