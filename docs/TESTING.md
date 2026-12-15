# 开发验证与 CI

工具链基线：Flutter **3.47.5**、Dart **3.13.4**。最低版本约束见 [pubspec.yaml](../pubspec.yaml)，解析后的依赖见 [pubspec.lock](../pubspec.lock)。Git 依赖固定到提交；不要在修复任务中顺手升级所有依赖。

## 本地轻量验证

在工程根目录执行：

```powershell
flutter pub get --enforce-lockfile
dart run build_runner build
flutter analyze --no-pub
flutter test --no-pub
python -m unittest discover -s test -p '*_test.py'
python .github/scripts/check_versions.py
pwsh -NoProfile -File test/updater_test.ps1
```

Python 和 PowerShell 测试只使用标准库与临时文件，不需要 Android SDK、Visual Studio 或打包工具。Windows 上进行本地 Flutter 单元测试时，如果只需要分析和 widget tests，可以在独立 Flutter 配置中关闭桌面构建目标，避免为 pub 插件链接启用系统开发者模式。不要把该本机配置提交到仓库；CI 使用自己的 Flutter 配置。

SDK、pub cache、分析器配置和临时目录应使用当前用户有写权限的目录。如果对本地工具做目录隔离，配置 `PUB_CACHE`、`APPDATA`、`LOCALAPPDATA`、`TEMP` 和 `TMP`，并仅在当前 shell 生效。不要把 token、签名文件或本机绝对路径写进项目。

[更新器回归](../test/updater_test.ps1) 验证发布 URL 与哈希要求、备份、覆盖失败时回滚、ZIP 路径穿越拒绝。测试在独立临时目录运行，不更新真实 IRIS 安装。保留失败时的 fixture 便于检查。

[短视频调度回归](../test/short_video_pool_scheduler_test.dart) 使用可控制完成时序的播放器替身，检查当前项优先、邻项串行、过期请求合并及后台卸载/恢复，包含后台停止出帧的生命周期场景；它不证明真实解码器和 GPU 资源占用。[显示尺寸稳定回归](../test/settle_video_output_test.dart) 检查预载槽位在可见之前拿到完整显示尺寸：尺寸已完整时不等待、不 seek；只有编码尺寸时最多原地 seek 一次；已在播放或用户已划到该页时立即收手。它用替身播放器验证判定逻辑，不证明 mpv 在暂停状态下一定给出 `dw`/`dh`。[目录扫描回归](../test/directory_scan_test.dart) 检查媒体筛选先于元数据读取、默认保留封面图片、枚举与批次取消，并用本地 HTTP 服务验证挂起的 WebDAV 搜索请求被取消。SAF 列表接口不支持中断已发出的平台调用，只能在返回后丢弃过期结果。

[窗口失焦暂停回归](../test/focus_pause_test.dart) 钉住失焦 / 聚焦条件、画中画例外、旧设置默认关闭与序列化；[hook 回归](../test/focus_pause_hook_test.dart) 用真实 `window_manager` 失焦 / 聚焦事件和假播放器验证暂停与续播接线。它不涉及真实 libmpv 解码或 Windows 窗口焦点，真机上仍要验证 Alt+Tab、最小化和画中画。

[短视频错误分型回归](../test/short_video_pool_lifecycle_test.dart) 覆盖三类后端消息：装载期错误（作废本次 open、可重试）、播放中告警（只记日志、不盖错误卡片）、播放后中断（保留媒体与进度、重试续播而不是重建纹理）。它用替身播放器验证状态机，不证明真实 libmpv 在分辨率切换时的纹理行为。

Windows 桌面端在「设置 → 关于 → 导出诊断日志」导出最近的应用日志（最多约 2 MiB）。本地会保留当前日志及一份滚动日志各约 2 MiB；导出会按原始字节读取最近内容，应用常见凭据遮盖后再交给系统保存。日志可能包含本地文件路径与后端错误详情，分享前仍建议自行检查。短视频黑屏排查时，复现一次后立即导出，以包含本次启动、打开目标、视频参数和播放结果记录。

[持久化健康轮询回归](../test/persistence_health_test.dart) 检查无错误及同一错误持续时不触发重复重建，错误来源/内容变化及恢复时仍通知界面，卸载后取消轮询。[弹层生命周期回归](../test/popup_lifecycle_test.dart) 检查左右弹层在应用/主题重建与尺寸变化时只加载一次并保持滚动位置，小幅拖动回弹、越过阈值后实际弹出路由。它们不替代 Android SAF 与真实播放器验证。

`third_party/media_kit_video` 是 `media_kit_video` 2.0.1 的本地副本，只改 `windows/video_output.cc`（见 [PATCH.md](../third_party/media_kit_video/PATCH.md)），用于规避上游 [media-kit#1484](https://github.com/media-kit/media-kit/issues/1484) 的纹理竞态闪退。它在 `analysis_options.yaml` 里被排除，不参与本项目的静态检查；升级该包前先确认上游是否已修复，修好后按 `PATCH.md` 的步骤移除副本与 `dependency_overrides`。

## CI 构建与签名

[CI workflow](../.github/workflows/ci.yml) 对 main、dev、fix 分支、PR 和手动运行执行分析与测试，再构建 Windows/Android。PR 的 Android 验证使用 debug APK，不需要发布密钥。受信分支的发布构建需要 `KEYSTORE`、`STORE_PASSWORD`、`KEY_PASSWORD`、`KEY_ALIAS` secrets；缺失时明确失败，不产出伪装成正式包的无签名 APK。

签名配置由 [prepare_signing.py](../.github/scripts/prepare_signing.py) 从环境变量生成，正确转义空白、反斜杠及 Unicode，并在构建后删除。不要把这些文件加入 Git。

Windows 制品为便携 ZIP、安装器、MSIX；Android 制品为三个 ABI 的 APK。正式发布仅在 main push、版本 tag 尚不存在且构建全部通过时创建；现有版本不会被覆盖。新 tag 显式绑定当前 `github.sha`。修改版本前同步安装器/MSIX 版本和 [更新日志](../CHANGELOG.md)：[check_versions.py](../.github/scripts/check_versions.py) 在 `analyze-and-test` 里比对 `pubspec.version`、`inno.iss` 的 `MyAppVersion`、`msix_config.msix_version` 与 `## vX.Y.Z` 段落，缺一即失败；[extract_log.py](../extract_log.py) 找不到段落或段落为空时也返回非零，Release 不会带着空正文创建。

## 便携更新的边界

应用精确选择 `IRIS-windows.zip`，只在 GitHub 元数据包含合法 SHA-256 digest、URL 绑定该版本且新更新器存在时提供自动更新。缺少 digest 时仍可打开发布页手动下载。

[PowerShell 更新器](../windows/iris-updater.ps1) 使用独立暂存目录，验证下载哈希和 ZIP 路径，等待原应用退出后备份将覆盖的文件；覆盖失败时尝试回滚。备份和恢复计划保留在更新器输出的位置。若回滚受阻或系统在文件替换期间断电，应从恢复目录或完整便携包恢复。SHA-256 防止下载损坏及确认后资产变化，不代替发布者签名；无法抵抗 GitHub 发布权限和元数据同时被接管。

更新器遵守系统 PowerShell 执行策略。应用等待启动握手，策略阻止脚本执行时保持原应用运行并显示下载错误，不修改系统执行策略。安装器/MSIX 不包含便携更新器。

## 平台回归

自动测试不能代替以下检查：

- Android 与 Windows 的真实 libmpv 网络错误、无效证书、自签名证书和跨域重定向。
- 播放中快速切换普通/短视频模式、清空队列、双指打断拖动、关闭窗口后的最终进度。
- 短视频弱网/高码率首帧与快速跨页；非画中画切后台后邻项卸载，恢复时当前项播放/暂停意图不变。`stop` 卸载邻项媒体，但仍保留可复用播放器和视频输出；实际 RSS、纹理/解码器占用与首帧延迟需要设备测量。
- 大型混合目录、网络盘与 USB 的首屏时间，导航/刷新后旧扫描的剩余 I/O；已发出的本地 `stat` 不能强制中断，取消后不再启动下一批。
- Android 存储 / 播放队列：打开含大量媒体的目录或长队列，滚动后停留至少 5 秒，不应反复出现加载指示或跳回初始位置；切换主题、旋转屏幕后仍保留列表状态。手动刷新与目录导航仍应重新读取，左右弹层滑动关闭后不能残留透明路由挡住播放器。
- Android SAF 授权跨重启、画中画、全文件权限与用户拒绝后的替代路径。当前历史保守排除没有持久授权记录的 content URI。
- Windows 从媒体目录启动应用后更新、长路径/中文路径、杀进程/断电恢复和文件被占用。
- Windows / Linux 实机的鼠标输入：滚轮调音量（含触控板细滚不跳步）、`Ctrl` + 滚轮缩放、右键 / 中键不切播放也不拖窗口、短视频模式的左上返回按钮与顶部拖拽条；桌面短视频里鼠标按住上下拖**不**翻页（触屏 / 触控板仍然可以滑），滚轮与 `↑` `↓` 照常切换。
- 真机的入口与状态：系统文件选择器 / 外部 Intent 打开 mp3 应进音频界面（封面 + 音频信息，不是黑屏）；授予「所有文件访问」后从系统设置返回，文件列表应自动刷新；关闭「总是从头播放」后音频应从历史位置续播；Windows 启动时窗口应直接落在记忆的位置与大小（不闪一下 1280×720）。
- Linux/macOS 实际挂载磁盘发现。**本仓库不构建、不验收 macOS / iOS**：`macos/Runner.xcodeproj` 的 deployment target 仍是 10.14、`ios/Runner.xcodeproj` 仍是 12.0，低于 `app_links` 等插件声明的最低版本，且仓库没有提交 `Podfile`（`flutter build macos|ios` 首次会按当前模板生成 platform，与工程 target 不一致，CocoaPods 解析阶段即失败）。发行 CI 只构建 Android / Windows，不存在的沙箱包不要再按此条验收。

保留 SDK、依赖和当前增量缓存。先记录失败端点/命令，再决定是否清理缓存；不要因网络失败删除唯一可复用的下载。
