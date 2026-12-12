# 2026-12-13 审计问题核实与收尾（v2.9.2）

基线：`main` @ `21be549`（v2.9.1+58 之上的两个未发布修复提交）。范围：`1212审计报告/06-iris-repair-lib.md`
与 `07-iris-repair-platform.md` 的问题清单。约束：只做代码层核实与静态 / 单测验证，不在本机构建或运行
安装包（本机没有 MSVC 与 Android SDK），Windows / Android 构建由 CI 验证。

## 一、逐条核实结果

### 06-lib（`lib/` 与桌面逻辑）

| 编号 | 问题 | 状态 | 依据 |
|---|---|---|---|
| 🟡-1 | legacy 迁移读取无兜底 | 已修 | `4bab9df` + `d2b8227`（关于页可重试、主档存在时也能搬回），v2.9.1 |
| 🟡-2 | 检查更新分不清「已是最新」与「查不到」 | 已修 | `382fcd3`，v2.9.1 |
| 🟡-3 | 本地磁盘枚举失败渲染成「暂无存储」 | 已修 | `9e20d32`（失败态可重试）+ `034b17f`（Android 通道报错同口径），v2.9.1 |
| 🟡-4 | Android Intent 打开的队列不落盘 | 本轮修 | `lib/store/use_play_queue_store.dart`：Intent 分支与桌面 / 在线两条路径同口径 `persistence.save(state)` |
| 🟡-5 | 备份导入丢弃坏条目完全静默 | 本轮修 | `lib/widgets/dialogs/backup_actions.dart`：确认框与完成提示都带「跳过 N 条」；整份不可读时说明原因。新增 `backup_import_dropped` / `backup_imported_dropped`（en/zh） |
| 🔵-1 | `.mp2` 归为视频、`.raw` 两张表重复 | 本轮修 | `lib/utils/check_content_type.dart`：`mp2` 移到音频表，`raw` 只在音频表声明（行为不变，去掉歧义） |
| 🔵-2 | 进度标签只给视频算 | 本轮修 | `lib/utils/playback_progress.dart`：音频与视频同口径，`duration == 0` 仍不显示 |
| 🔵-3 | `AppState` 死字段 `zoom` / `autoCheckUpdate` / `VideoRotation` | 本轮修 | `lib/models/store/app_state.dart`：三处删除并重跑 freezed / json_serializable；`zoom` 只留 `PlayerUiState` 那份（仍被缩放面板使用） |
| 🔵-4 | 导入备份不重置随机播放 | 本轮修 | `backup_actions.dart`：「替换当前」后 `updateShuffle(false)`，与 `files.dart` 打开文件同口径；新增 widget 测试 |

`07` 侧同一处问题（Android 队列落盘）在 06-🟡-4 一并处理。

### 07-platform（Windows runner / CI / 工程配置）

| 编号 | 问题 | 状态 | 依据 |
|---|---|---|---|
| 🟡-1 | 单实例丢弃「用 IRIS 打开」的文件 | 已修（过渡方案） | `9eb59e4`：命中已有实例且命令行带打开目标时 `MessageBoxW` 明说文件没有转交。真正的跨进程转发（`WM_COPYDATA`）没有做 —— 需要在 runner 加消息通道并在 Dart 侧接一条「外部路径进队列」的路径，属独立特性 |
| 🟡-1 附带 | `IsOwnWindow` 用 `MAX_PATH` 缓冲查进程路径 | **未修（已记录）** | 只在安装路径 >259 字符的便携版上才会找不到旧窗口；本机没有 MSVC，无法编译验证，避免为低影响项在发版提交里引入未编译过的 C++ |
| 🟡-2 | dev / fix 分支也用生产 keystore 签名并上传 APK | 已修 | `4f22528`：签名、release APK、上传三步的 `if` 收窄为 main 推送，其余走 debug 验证构建 |
| 🟡-3 | macOS / iOS 工程与 Flutter 3.47 模板、插件最低版本不匹配 | 本轮按「文档化不验收」处理 | `docs/TESTING.md` 写明本仓库不构建、不验收这两个平台及原因。工程 target 未改：本机无 macOS / Xcode / CocoaPods，改完无法验证，反而会让文档继续承诺一条走不通的路径 |
| 🔵-1 | CHANGELOG 缺段落时发布空正文 | 本轮修 | `extract_log.py` 改为找不到段或段落为空都返回非零；`test/extract_log_test.py` 覆盖 |
| 🔵-2 | 三处版本号手工同步、CI 无校验 | 本轮修 | `.github/scripts/check_versions.py` + CI `analyze-and-test` 步骤；比对 `pubspec.version`、`#define MyAppVersion`、`msix_config.msix_version` 与 `## vX.Y.Z` 段落，`test/version_consistency_test.py` 覆盖 |
| 🔵-3 | 便携更新器不清理新版本已删除的旧文件 | **未修（已记录）** | 改为「移到 `backup/removed/` 并写进 `recovery.json`」是更新器的行为变更，需要在 Windows 实机跑 `test/updater_test.ps1` 与断电 / 占用场景；本轮不引入未验证的文件删除逻辑 |
| 🔵-4 | Android 清单声明了运行时从不申请的媒体权限 | **未修（已记录）** | 删掉 `READ_MEDIA_AUDIO/VIDEO` 理论上是空操作（运行时从不申请，全文件访问已覆盖），但审计要求真机确认文件列表；本机没有设备，留待有设备时连同权限文案一起处理 |

## 二、本轮改动的验证方式

- `flutter analyze --no-pub`：No issues found。
- `flutter test --no-pub`：全量单测（含 `backup_import_test.dart`、`file_item_type_test.dart`、
  `ui_cleanliness_test.dart` 的新用例）。
- `python -m unittest discover -s test -p '*_test.py'`：CI 辅助脚本（签名、版本一致性、CHANGELOG 抽取）。
- `python .github/scripts/check_versions.py`：本地跑一次，确认 `2.9.2 / 2.9.2.0 / 2.9.2 / ## v2.9.2` 一致。
- `test/updater_test.ps1`、`actionlint`：CI 工作流与更新器脚本的静态检查。
- Windows / Android 的真实构建、安装包与真机行为由 CI 发版流程验证；本机没有 MSVC / Android SDK。

## 三、留给后续的项

1. 单实例跨进程转发（07-🟡-1 的 (a) 方案）与 `IsOwnWindow` 的超长路径处理：需要 Windows 编译环境与
   一次真机「双击第二个文件」的回归。
2. `07-🔵-3` 更新器清理旧版本残留、`07-🔵-4` 清单权限收敛：需要 Windows / Android 实机。
3. `lib/utils/queue_backup.dart` 的 m3u 导入会跳过非媒体行（注释说明是有意为之），目前不计入
   「跳过 N 条」统计 —— 若以后要报，需要先决定「m3u 里的网页链接」算不算坏条目。
