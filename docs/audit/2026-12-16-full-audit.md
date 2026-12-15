# IRIS 3.1.x 全量审计与修复（2026-12-16）

基线：`main` @ `4a30653`（v3.1.0+68），工作区干净。范围：`lib/`、`windows/`、`android/app/src/main/`、`.github/`、`inno.iss`、`test/`。按功能链拆为普通播放、短视频、持久化/队列、存储/网络、播放器交互、窗口/设置、存储 UI、平台/CI 八块并行只读审查，确认后集中修复。未逐行审阅生成文件（`*.freezed.dart` / `*.g.dart` / `app_localizations*.dart`）或上游未改动的第三方实现。

## 已修复（确认项）

| 严重度 | 触发与影响 | 修复位置 |
|---|---|---|
| 🟡 | Android 切后台时仍在装载的普通/短视频会在后台继续自动出声 | 普通/短视频共用生命周期层监听 `isPlaying`，后台期间补暂停；`use_player_engine` 的 `shouldPlay` 增加失焦/后台保护；`ShortVideoPool` 增加 `setPausedInBackground` / `resumeIfPausedInBackground` 并在后台拦截 `playSlot`。 |
| 🟡 | PC 失焦暂停后，装载完成的自动补播可能在后台把视频重新放起来 | `WindowFocusState` 记录窗口焦点与自动暂停状态；`shouldSkipAutoPlayForFocusLoss` 让普通/短视频补播入口在失焦时不再抢播。 |
| 🟡 | 标题栏关闭按钮在历史保存异常时跳过 `windowManager.close()`，导致窗口关不掉 | 关闭按钮先尝试保存，保存失败只记日志，仍执行 `windowManager.close()`。 |
| 🟡 | 运行期错误点重试会重新 open 并退回历史落盘点 | `PlaybackLoadSession.clearRuntimeError` 只清除运行期错误；主播放器 `play()` 对运行期错误直接续播，不重建纹理。 |
| 🟡 | 双指缩放时第一指继续触发横滑 seek / 纵向调节 | 双指按下时关闭拖动 delegate 并取消已跟踪拖动；识别器在 `delegate.enabled=false` 时立即拒绝移动。 |
| 🟡 | 收藏星标按 List 实例比较，重启或导航后星标丢失并可能重复收藏 | 改为内容比较并给 `addFavorite` 增加去重。 |
| 🟡 | 本地目录不存在被当作“空文件夹”，没有错误态和重试 | `getLocalFiles` 在目录不存在时抛 `FileSystemException`，复用文件面板错误分型。 |
| 🟡 | 备份导入“合并”使用弹框前旧队列快照，覆盖期间自动连播/外部打开结果 | 确认后重新读取当前队列状态再做合并。 |
| 🟡 | 替换队列入口对随机播放处理不一致 | 新增 `replacePlayQueue` 统一关闭随机；文件选择、拖放、打开链接、历史、命令行/Intent 等入口统一使用。 |
| 🟡 | 短视频切随机/恢复顺序会把当前视频停止并从头重开 | `ShortVideoPool.reconcile` 按稳定 `PlayQueueItem.index` 重映射槽位，不再按旧 feed 位置误释放。 |
| 🟡 | 短视频批量进度落盘单条失败会丢掉同批其余进度 | 逐条 try/catch，写完同批后再抛出第一个错误。 |
| 🟡 | 窗口保存后只有底部露在屏内时，无边框窗口既看不到标题栏也无法拖动 | `isWindowVisibleInFrame` 要求顶部标题栏带可见，否则恢复时居中。 |
| 🟡 | Android 无 SD 卡被当作枚举失败，导致发现缓存永不生效 | SD 卡 `SDCardNotFound` 不设置 `failed`。 |
| 🟡 | 卸载器依赖已移除的 `libass.dll` 识别运行中的 IRIS，卸载提示/强杀路径失效 | `inno.iss` 改为按安装目录匹配 `iris.exe`，并让 `taskkill` 等待结束。 |
| 🟡 | Release 只按 tag 存在判断幂等，tag 存在但 Release/资产不完整时无法自愈 | `release_metadata.py` 校验 Release 非草稿且 5 个资产全部上传，缺失则允许重跑修复。 |
| 🟡 | 焦点暂停自动补播竞态、更多菜单 MenuAnchor 未计入弹层、触屏静音/音量键不一致、延迟单击重读状态 | 见上；同时补齐主播放器/短视频/存储/窗口相关回归。 |
| 🟡 | 短视频装载完成后在 Android 后台仍自动播放 | 生命周期层增加后台 `isPlaying` 补暂停；短视频池在后台禁止自动 `playSlot`，回前台按前台语义恢复。 |

## 已修复（体验/数据完整性）

- **回放音量均衡当前媒体即时生效**：切换 `replayGain` 时重新应用属性，不再等下一首。
- **键盘事件消费**：主播放器 `KeyboardListener` 改为带 `onKeyEvent` 的 `Focus`，已处理快捷键返回 `handled`，避免焦点在控制栏按钮时 Space/Enter/方向键二次触发；隐藏控制栏使用 `ExcludeFocus`。
- **控制栏“更多”非路由菜单**：`PlayerUiStore.isMoreMenuOpen` 记录 `MenuAnchor` 开关，自动隐藏和自动 PiP 判断把它视为弹层。
- **延迟单击保留按下时意图**：`PlayerTapGestureRecognizer` 传递点击时的控制栏/播放状态，控制栏隐藏或播放状态在 300ms 内变化不再反向执行。
- **静音时方向键调音量解除静音**：与其他音量入口一致。
- **WebDAV 目录路径 URI 编码**：`buildWebDAVPath` 逐段编码 `#` / `?` / `%`，目录浏览和测试连接使用同一路径；搜索失败在根目录报错、子目录失败计入失败数并区分“部分目录未读”与“无结果”。
- **SAF 条目保留 storageId/storageType**：Android SAF 音频封面等依赖存储身份的功能恢复。
- **Android 后台暂停在 `hidden`/`paused` 后开始的播放**：新增 `isPlaying` effect，覆盖异步装载完成或自动连播的情况。
- **备份导入支持当前 `{schema, data}` 落盘 JSON**；`FileKeyValueStore` 目录瞬时失败后重试不再复用已失败的 Future。
- **存储删除前确认**：避免误删 WebDAV 凭据与收藏；多段 `basePath` 的面包屑不再越界导航。
- **便携更新退出前 flush 状态**：复用 `flushDesktopStateForExit`，更新器握手等待延长并在失败时终止子进程，更新器互斥防止并发替换；`PATCH.md` 补充 fork 移除步骤。
- **搜索/文件错误分型**：Dio/PlatformException 已在存储边界改判为稳定异常（当前 `file_list_error_reason.dart` 主要覆盖超时、Socket/HTTP、文件系统、PlatformException、StateError）。

## 验证

- `flutter analyze --no-pub`：No issues found。
- `flutter test --no-pub`：**487 项全部通过**。
- `python -m unittest discover -s test -p '*_test.py'`：**16 项通过**。
- `pwsh -NoProfile -File test/updater_test.ps1`：通过。
- `git diff --check`、版本号一致性：发布前执行。
- 新增回归：`short_video_pool_lifecycle_test`（随机重排保持当前槽位、批量保存单条失败不丢同批）、`short_video_pool_scheduler_test`（Android 后台暂停/前台恢复）、`persistence_test`（目录瞬时失败后重试）、`ci_helpers_test`（Release 完整性幂等）、`shuffle_test`（停止态随机）、`webdav_uri_test`（目录编码）、`window_state_test`（只露底部时不可见）、`player_gesture_test`（双指不触发 seek）、`player_tap_recognizer_test`（延迟单击保留意图）、`playback_load_session_test`（清除运行期错误不重开）等。

## 仍待真机确认 / 未修项

- Windows/Android 真机：Android 后台装载后暂停与回前台恢复、SAF 目录/音频封面、WebDAV 真实服务器带 `#`/`?`/`%` 目录、Windows 混合 DPI 多屏窗口记忆、无边框窗口离屏恢复、安装器卸载运行中进程、便携更新握手/互斥与退出前 flush。
- 未在本轮实现：Windows 单实例跨进程文件转发、SEC 方案 B 的音频焦点/媒体通知/前台服务、更新器清理旧版本残留文件、macOS/iOS 构建与验收、混合 DPI 窗口坐标的物理像素存储改造（本轮只收紧离屏判定）。
- 第三方 `media_kit_video` fork 仍需按 `PATCH.md` 的升级核对清单评估移除时机。
