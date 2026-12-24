## v3.1.2

### 修复

* **Windows 便携版自动更新真正可用。** 更新器的互斥名改用 .NET Framework 也支持的 SHA-256 算法（旧写法依赖 .NET 5+ 才有的 `SHA256.HashData`，在应用实际调用的 Windows PowerShell 5.1 上直接抛错，更新流程根本起不来）；同时修正启动参数里把字面量 `$pid` 当成父进程号传入的问题——PowerShell 无法把它绑到整数参数上，更新器会在握手前退出。CI 增加一次 Windows PowerShell 5.1 下的更新器回归，避免只在 `pwsh` 里通过。
* **后台进得晚的页面也会保存。** 改为直接监听应用生命周期事件，不再依赖界面重建：窗口隐藏 / 暂停期间停帧时，切后台也会记录「因后台暂停」并落盘进度，回前台只续播这一种；后台才装载完成的视频不会自动出声。用户自己暂停、画中画小窗、`autoPlay` 关闭时不自动播放的行为保持不变。
* **清错重试不再跳回旧进度。** 播放进度恢复按「条目 + 成功装载代次」去重，运行期错误后点重试只清错误、不重新 seek 历史位置。
* **临时队列不再冲掉原队列。** 删除仅本次会话有效的 SAF 条目时，不再把打开 SAF 之前保存的队列快照写成空；混合队列删到只剩 SAF 条目仍会正确落盘。

## v3.1.1

### 修复

* **Android 后台不再出声。** 切到后台或锁屏时仍在装载的普通视频和短视频，装载完成后不会再自动开始播放；回到前台后按原前台状态恢复。
* **桌面端更可靠。** 窗口失焦暂停后不会被装载完成时的自动补播重新放起来；标题栏关闭按钮在历史保存异常时仍能关闭窗口；运行期错误重试不再重新打开并退回历史进度。
* **输入与控件。** 双指缩放不再误触发横滑快进 / 亮度音量；控制栏或快捷键处理过的按键不再被聚焦按钮二次触发；更多菜单打开期间控制栏不会自动收起；静音时方向键调音量会解除静音。
* **存储与队列。** 修复收藏星标重启后丢失并重复收藏、本地目录不存在被误报为空文件夹、WebDAV 目录名含 `#` / `?` / `%` 无法进入、搜索失败被误报为无结果、SAF 音频丢失存储身份、短视频批量保存进度单条失败会丢同批其余进度、随机播放切换时短视频当前项被重新打开等问题；队列替换入口统一关闭随机，备份导入支持当前 schema 文件，删除存储前增加确认。
* **平台与发布。** Windows 卸载器按安装目录识别运行中的应用并等待进程退出；便携更新器增加互斥、延长启动握手并在失败时终止子进程，退出前刷新本地状态；Release 只有在 5 个资产全部上传且非草稿时才算已完成。

## v3.1.0

### 桌面端

* **新增「窗口失焦暂停」（类似 PotPlayer）。** 在「设置 → 播放」打开「窗口失去焦点时暂停」后（默认关闭），切换到其他窗口会自动暂停，切回时只续播由它暂停的内容；画中画小窗和用户自己暂停的播放不受影响。视频在窗口失焦后才加载完成并开始播放时也会被暂停。

### 播放体验

* **控制栏自动隐藏的默认延迟从 5 秒缩短为 3 秒。** 可在「设置 → 播放 → 隐藏延迟」中调整；升级前已经保存的 5 秒设置不会被覆盖。

## v3.0.0

### Windows

* **改善连续切换横竖屏、不同分辨率视频时的闪黑和卡顿。** 播放前核对当前视频和画面的尺寸，避免把上一条视频或占位画面当成新视频的首帧。切换中画面创建失败时，会在下次刷新时重试。
* 修复快速切换视频、预载时关闭窗口可能卡住的问题。关闭时即使单条历史记录保存失败，也会继续保存其他状态。
* 修复全屏切换重复触发、旋转视频窗口比例不对，以及断开副屏后窗口可能出现在屏幕外的问题。
* 从资源管理器打开文件时，按 Windows 路径匹配目标。目录扫描漏掉目标时只尝试打开指定文件，避免误播第一项。

### Android

* 从文件管理器连续打开 A、B、再打开 A 时，最后一次选择可以正常生效。较慢的文件查询也不会覆盖后一次选择。
* 临时授权的文件不再覆盖原有的可恢复队列。混合队列重启后按播放顺序恢复，随机播放时也能选中合适的下一项。

### 播放与进度

* 修复快速划过短视频或清空队列后，上一条视频仍可能出声的问题。
* 修复拖动进度时切换视频可能保存错条目，以及连续换片后部分进度未及时保存的问题。

## v2.9.9

### 修复

* **Windows 短视频连续切换时「隔一条卡一下 / 闪一下黑」的问题。** 根因是 Windows 上所有播放器共用一个渲染线程，而视频尺寸变化要重建纹理并换一个新的 texture id。暂停预载的播放器只报编码尺寸，显示尺寸要等解出一帧才有；原来的流程要等用户划到这一条、开始播放后才应用新尺寸，于是重建纹理正好发生在画面已经可见的时候 —— 表现为闪一下黑或者卡一下。现在：
  * `media_kit_video` 的本地副本在 `SetSize` 里就把尺寸应用到渲染线程（`CheckAndResize` + `Render`），不再等下一次 mpv 出帧；
  * 预载的邻项在仍被加载占位遮住时，等新媒体的显示尺寸齐全（必要时原地 seek 一次触发解码），并顺带把首帧画出来；用户已经划到这一条时不再多等。

### 优化

* **桌面端短视频不再用鼠标按住拖动翻页。** 鼠标左右滑是「调进度」，纵向拖一格就翻页很容易误触；PC 上有滚轮、`↑` `↓`、`Ctrl + ←/→`、媒体上一曲/下一曲键，够用。触屏、触控板与手写笔的上下滑动保留，手机行为不变。

## v2.9.8

### 修复

* **修复 Windows 短视频连续切换时部分视频有声音却黑屏的问题。** 播放器只返回原始宽高时，使用这组尺寸显示画面。收到完整的显示尺寸后，再按显示比例和旋转方向调整。
* 复用播放器时清除上一条视频的显示状态，避免旧画面干扰下一条视频。

## v2.9.7

### 修复

* **Windows 有声音没画面。** 普通播放和短视频改用复制回内存的硬件解码路径，启动时等待视频纹理离开占位尺寸。若仍黑屏，退出应用后可在 PowerShell 中运行 `$env:IRIS_SOFTWARE_VIDEO='1'; .\iris.exe` 试用软件解码和渲染。
* **减少短视频和播放队列换片时的黑屏。** 复用播放器时等待新视频报告有效画面尺寸，避免上一条视频的首帧信号提前放行。视频输出初始化失败时显示错误并允许重试。
* **修复快速切换时旧视频抢回播放的问题。** 换片后，旧请求完成准备或网络重试时不会再打开上一条视频。
* **修复短视频跨多条跳转时的黑屏。** 从队列选中远处的视频时直接定位到目标页，避免滑过没有加载画面的中间页。

## v2.9.6

### 修复

* **为CI全量测试失败保留逐测试报告。** Flutter测试使用expanded reporter和串行运行，并额外上传JSON测试结果，CI失败时可定位具体失败用例和堆栈；完整套件通过时保持通过条件不变。

## v2.9.5

### 修复

* **诊断日志测试在非 Windows CI 中无法写入日志的问题。** 持久化诊断日志仍只在 Windows 应用运行时启用；单测注入隔离日志目录时启用测试写入，不再因 Linux CI 平台判定跳过记录。

## v2.9.4

### 修复

* **Windows 桌面新增诊断日志导出。** 应用在本地滚动记录带时间戳的诊断信息，设置 → 关于可导出近期日志以便排查短视频黑屏、无声问题。日志最多保留两份各约 2 MiB 的滚动文件，导出最多 2 MiB；常见 URL 用户信息、token、密码、API key 参数会在记录和导出时遮盖。日志仍可能包含本地文件路径，设置页会提醒分享前检查内容。
* **短视频播放链路补充阶段与状态日志。** 记录目标文件、槽位、打开阶段、视频参数及播放调用结果；未捕获 Flutter 异常进入本地日志并继续由框架报告。
* **短视频播放调用失败不再无声失败。** 自动播放、手动播放和运行期续播共用错误可见化路径；失败时暂停目标槽位并显示可重试提示。过期异步播放完成时不会继续占用声音。
* **修正 Windows 本机与 CI 测试环境的日志启用边界。** 生产应用仍仅在 Windows 持久化诊断日志；隔离目录测试可在其他平台显式启用日志写入。

## v2.9.3

### 修复

* **短视频切换后黑屏且无声时不再静默失败。** 播放器池的自动播放、手动播放和运行期续播原先会忽略 `play()` 异常，可能留下没有画面、没有声音也没有错误提示的页面。现在记录异常并通知界面，显示可重试的错误卡片；异步播放完成时若用户已切到另一条，则暂停过期槽位，避免迟到的播放打断当前视频。

## v2.9.2

### 修复

* **桌面短视频播放中整窗闪退（`0xC0000409` / BEX64）。** 崩溃转储显示 `media_kit_video_plugin.dll` 在光栅线程弹外部纹理时 `std::unordered_map::at()` 命不中纹理 id，抛出 `std::out_of_range` 穿过 `noexcept` 边界 → `std::terminate` → `abort()` → `__fastfail(7)`（WER 里是 `0xc0000409`，模块名却常指向 `flutter_windows.dll`）。这是 `media_kit_video` 2.0.1 的竞态：它先发布纹理 id、后把描述符放进 map（`~VideoOutput` 里顺序反过来），光栅线程在中间进来就会踩空；视频分辨率一变就要重建纹理，命中概率大增。短视频模式同时养着三个 `Player` + `VideoController`，切视频、划走再划回都在重建纹理，比普通播放高得多。上游 <https://github.com/media-kit/media-kit/issues/1484> 仍开着、最新发布版仍是 2.0.1，所以改为 `third_party/media_kit_video`（2.0.1 的本地副本，只改 `windows/video_output.cc`）：id 等 map 填好之后再发布、销毁前先撤掉 id、所有查找改用 `find()`（缺条目返回空描述符 = 少画一帧，不再抛异常）。补丁说明与移除步骤见该目录下的 `PATCH.md`。
* **短视频不再把「播放中的后端日志」当成「视频加载失败」。** 以前槽位对后端的 error 流一律作废当前装载并显示「无法播放」：mpv 的日志级 error 里混着解码器/音频设备的瞬时告警（例如硬件解码回退），于是明明在播的视频也会被一张错误卡片盖住，点重试又重新 `open` 一次。现在分三种情况：还在播放（画面/声音没断）只记日志；已经播过再报错算「播放中断」，保留媒体与进度，重试只续播、不重建纹理；从未播起来才算装载失败，作废本次 `open` 并给原因。
* **短视频错误卡片能看出原因。** 槽位保留原始错误对象与「运行期 / 装载期」标记，与主播放界面同口径：装载失败按「无法播放」+ 一行短原因（超时 / 文件不存在 / 网络 / 解码），运行期中断显示「播放中断」，重试按钮对应续播或重新装载。
* **短视频 `open` 补上超时。** 以前槽位只等原生 `open` 完成，网络源卡在握手上时这个槽位会一直停在装载态（池里当前项与预载一起卡住，界面只剩转圈）。现在与主播放界面同口径：本地 15 秒、`http(s)` 30 秒，超时按装载失败给原因，可重试。
* **关窗时闪退（`0xC0000005` → `0xC000041D`）。** 关窗时 `~FlutterViewController` 会 `DestroyWindow` 掉 Flutter 视图子窗口，它同步派发的 `WM_PARENTNOTIFY` 又回到本窗口的 `MessageHandler`；此时 `flutter_controller_` 还非空（`= nullptr` 走 `unique_ptr::reset()`，先析构再置空），而控制器里的 `view_` 已被引擎置空，转发的消息就在 `flutter_windows.dll` 读 `[NULL+0x10]`。现在先 `release()` 摘掉指针再销毁控制器；`WM_FONTCHANGE` 补空指针判断，`DefWindowProc` 改用实参 `hwnd`。
* **Android「打开方式 / 双击关联文件」打开的队列现在会落盘。** 桌面与在线两条路径都会立刻 `save`，只有 Android 的 Intent 分支直接 `return` 了内存里的 `PlayQueueState`：用外部入口播放后直接退出，下次启动会回到上一次的队列，而 `autoPlay` 已经写成 true，于是自动播的是旧文件。现在三条路径同口径。
* **导入备份不再静默丢条目。** 备份里的坏条目一直只丢自己并统计了数量，但导入界面只报「已导入 N 条」；现在确认框和完成提示都会写明跳过了多少条（整份备份都读不出来时也说明原因，不再只弹「队列为空」）。「替换当前」还会像「从文件夹打开文件」一样关掉随机播放 —— 备份里存的是文件原始顺序，覆盖后继续挂着随机图标只会让人以为顺序被洗过。
* **`.mp2` 按音频处理。** MP2 是 MPEG-1/2 音频层 II（广播与老素材常见），以前列在视频表里：`.mp2` 音频会走视频分支（黑屏、没有封面，还会被算进短视频模式与画中画）。`.raw` 在音频 / 图片两张表里都出现过，实际一直是音频先命中，现在只在音频表里声明（行为不变，去掉歧义）。
* **音频的历史进度也显示百分比。** 文件列表 / 队列 / 历史共用的进度标签以前只给视频算，听了一半的专辑在列表里看起来像从没播过；现在音频与视频同口径（`duration == 0` 时仍然不显示，不会出现 `NaN%`）。

### 构建与文档

* **发版前校验三处版本号。** tag 由 `pubspec.yaml` 推导，但安装器的 `MyAppVersion` 与 MSIX 的 `msix_version` 是另外两处手写常量；漏改其一就会发出 tag、控制面板版本与 MSIX 清单互相不一致的包，更新器提示「有新版本」却装到旧版本号。CI 的 `analyze-and-test` 现在跑 `.github/scripts/check_versions.py`，不一致直接失败（不再需要构建即可发现）。
* **CHANGELOG 缺段落时发布步骤直接失败。** `extract_log.py` 以前找不到 `## <tag>` 还是写出空文件并正常退出，于是 Release 正常创建、正文为空、CI 全绿。现在脚本找不到段或段落为空都返回非零，在创建 tag 之前就拦住。
* **macOS / iOS 明确为「不构建、不验收」。** 两个工程的 deployment target（macOS 10.14 / iOS 12.0）低于 `app_links` 等插件的最低版本，仓库也没有提交 `Podfile`，`docs/TESTING.md` 里那条 macOS 沙箱包验收项在当前提交状态下没有可复现的构建路径；现在写明不作为验收项（发行 CI 只构建 Android / Windows）。

## v2.9.1

### 修复

* **本地磁盘枚举超时不再显示成「暂无存储」。** 以前「枚举失败 / 超时」和「确实没有磁盘」都压成同一个空列表：映射了但当前不可达的网络盘让这一轮枚举超时，存储面板就说「暂无存储」，收藏行跟着变成点不动的死行。现在本地发现结果带回失败标记：等待中是加载态，失败显示「读取本地磁盘超时或失败，请重试」并带「重试」按钮，只有真的没有磁盘才是「暂无存储」；收藏行在本地发现失败时把副标题换成「存储不可用」并保留删除入口。Android 上某个存储通道报错同样算失败（已取到的存储照常显示，只是会重试）。
* **检查更新区分「已是最新」与「查不到」。** 超时、非 200、GitHub 限流、资产缺失以前全部落到「没有新版本」——把「查不到」说成「已经是最新的」。现在检查结果分四态（有新版本 / 已是最新 / 检查失败 / 平台不支持）：失败时设置行显示「检查失败，点按重试」（再点一次就是重试），原因用一行提示给全（网络不可用或超时 / 服务器返回异常 / 版本信息不完整）；Linux、macOS 这类没有内置更新入口的平台行为不变。
* **旧版加密存储的迁移读取单独兜底。** 安全存储后端暂时不可用（DPAPI / keystore 故障）时，旧版数据的读取会让设置、播放队列、历史三个 store 一起进「加载失败、拒绝写入」，而真实数据其实没坏。现在这一步单独捕获：失败只跳过这一轮迁移、保留原档、照常用主后端读写；每次启动都会再试读一次，主档已经写过也不会漏掉 —— 关于页给「旧版数据还没迁移（原数据仍保留）」提示和「重试迁移」按钮，点了才会用旧数据替换当前状态（不自动覆盖，避免丢掉迁移失败之后新写入的设置 / 队列 / 历史）。坏档归档重置那条链路没有改动。
* **Windows 已有窗口时明说文件没有转交。** 应用已在运行时用「打开方式」打开第二个文件，以前只把旧窗口抬到前台就退出，命令行里的路径被静默丢弃，看起来像「这个文件打不开」。现在会明确提示「要打开的文件没有转交给已有窗口」，请把文件拖入窗口或用应用内「打开文件」。完整转发需要 Dart 侧接收端，留待后续。
* **CI 不再在非发布分支用正式签名出包。** `dev`、`fix/**` 等分支的推送以前也会准备生产 keystore、构建 release APK 并上传三个可安装包；现在签名、构建 release APK 与上传都只在 `main` 推送时发生，其余分支（含手动运行与 PR）只做一次不带密钥的 debug 验证构建。
* **导入 m3u / m3u8 时条目名不再变成一整条路径。** 播放列表是跨平台传的：Windows 导出的 `D:\v\ep1.mkv` 在 Android / Linux 上不算本地路径，取文件名会把整行当成名字，导入后列表标题是一整条路径。现在两种分隔符都认，只取最后一段（顺带修掉了 CI 上因此稳定失败的那条用例）。

## v2.9.0

### 新功能

* **播放队列 / 历史可以备份与恢复了。** 队列面板标题栏新增「备份」菜单，设置 → 关于新增「导出播放队列」（JSON / M3U8）、「导出播放历史」和「从备份导入」。JSON 备份可以回灌 —— 换机、清空、坏档重置之后都能恢复；M3U8 可以直接给 VLC / mpv 打开。导入队列必须二次确认，可选「替换当前」或「合并到末尾」（合并会重新编号并保留当前选中项）；m3u / m3u8 也能导入，`content://` 等会话级条目按落盘规则跳过。
* **音量均衡（ReplayGain）。** 设置 → 播放新增开关：带 ReplayGain 标签的音频按 `replaygain=track` 播放，不同压制源的音量差异不用再来回调；无标签文件行为不变，原生后端不支持时静默降级并记日志（不影响播放、不弹错）。
* **桌面画中画小窗记住位置与尺寸。** 小窗拖动 / 缩放后的位置单独记忆，下次进小窗不再被拽回右下角；它和普通窗口记忆是两个字段，退出小窗不会把主窗口改成小窗尺寸。记忆位置不在可见区域（拔掉副屏 / 改分辨率）时回退到右下角默认位置。
* **拖入文件 / 文件夹有反馈了。** 拖入文件夹或非媒体文件时提示「未识别到可播放的媒体文件；文件夹请从存储面板打开」，可播放时提示已载入的文件数 —— 不再出现「拖进去毫无反应、像功能坏了」。
* **持久化提示可直达「关于」。** 本地状态读写失败时，顶部常驻 Banner 尾部新增「查看」按钮，直接打开「关于」面板（保留坏档 / 重新读取入口都在那里），不用先点设置再翻到最下面。
* **短视频模式显示队列位置。** 返回按钮旁常驻低对比度小字 `3 / 27`（不拦截手势），滑走几条后仍知道自己在队列第几条。

### 修复

* **启动不再卡首帧。** 磁盘 / 网络位置的枚举移到后台 isolate（带超时与降级），UI 线程不再同步扫盘；发现结果缓存 60 秒。
* **Windows 单实例。** 重复启动只激活已有窗口，不再双开互抹播放队列 / 历史 / 窗口记忆。
* **播放失败能看出原因。** 区分装载期失败（播放失败）与运行期中断（播放中断），显示超时 / 连接配置变更 / 文件不存在 / 证书 / 网络 / 解码等一行短原因；网络源首次失败自动重试一次，本地文件与配置类错误不重试，网络源 open 超时放宽到 30 秒。
* **Android 切后台 / 锁屏暂停播放**，回到前台按原状态续播；音频补上 `audio/*` 的「打开方式」，mp3 可以从文件管理器进入。
* **拖完进度条立刻崩溃 / 被强杀不再丢位置。** seek 落定后补一次进度写盘（8 秒节流，连续拖动不会写爆磁盘）。
* **目录读取失败区分原因并可重试。** 网络超时 / 无法连接 / 无权限或路径不存在 / 连接配置变更分别给出文案，错误卡片带「重试」按钮；只有图片 / 文档的目录不再被说成「文件夹为空」，而是「没有可播放的媒体文件」并提供「显示全部文件」。
* 停止态「加入播放队列」后选中新增条目（不再停在空态）；同一文件经不同入口共享同一续播点（历史键按规范化路径计算并迁移旧键）；删除当前存储按实例判断，不再误清同 id 的兄弟项；持久化恢复入口中英本地化，安全存储后端重置前说明真实后果。
* **回归。** 新增 `queue_backup_test`、`replay_gain_test`、`seek_settle_save_test`、`file_list_error_reason_test`、`picture_in_picture_bounds_test`、`app_state_new_fields_test` 等，完整测试与 `flutter analyze` 全部通过。真实 WebDAV / 网络盘的错误文案分布、ReplayGain 读回值、双屏 PiP 记忆与真机后台行为仍需实测。

## v2.8.9

### 修复

* **存储 / 播放队列不再持续刷新或跳回原位**：持久化健康检查仅在错误状态变化时通知界面，不再每 500ms 无条件重建应用；弹层的滑动容器 key 在同一路由内保持稳定，主题与窗口尺寸变化不再销毁目录读取和列表滚动状态。
* 弹层首次越过滑动关闭阈值即关闭，避免只触发一次阈值更新时内容消失但路由仍留在栈中。补充健康轮询及左右弹层状态保持、尺寸变化、滑动关闭回归。
* 存储权限变化时重新扫描目录，避免从系统设置授权返回后仍显示无权限时缓存的空列表或错误。

## v2.8.8

### 持久化失败可见、可恢复

* **本地状态读取/保存失败不再只写日志**：设置、历史、播放队列、存储/收藏任一 JSON 读写失败时，主界面显示常驻提示「本次修改可能不会保存」，设置 → 关于中列出失败项与原因。
* **新增「先保留坏档并重置」入口**：只对有错误的 store 显示。应用私有 JSON 会先改名为 `.corrupt-时间戳`（主文件、`.bak`、`.tmp` 都保留），再清除并写入默认状态；用户确认前不会删原始数据。WebDAV 凭据仍在 Secure Storage，不纳入 JSON 重置。
* **桌面关窗前 flush 所有 JSON store**：播放进度/窗口状态保存后，逐个等待设置、历史、队列、存储状态写入完成；失败会记录并短暂改标题提示后再正常退出，不会因为写失败把窗口卡死。
* 新增持久化回归测试：加载失败拒绝覆盖；显式重置先归档损坏 JSON 并写默认状态。

## v2.8.7

### 更新日志

* **高 DPI 下桌面画中画跑到屏幕外。** `window_size` 报的是物理像素，`window_manager.setBounds`
  收的是逻辑像素：150% 缩放下小窗目标坐标被当成物理值直接交给逻辑 API，窗口整体跑到屏幕外
  （125% 时只剩几十像素可见）。现在统一换算成逻辑像素再算落点，并把「窗口记忆恢复到屏外」的
  可见性判断也改成同一口径（拔掉副屏后不会再恢复到看不见的位置）。
* **删一个本地存储会连带删掉其它本地存储与全部本地收藏。** 所有本地文件夹以前共用
  `id = 'local'`，而删除是按 id 过滤的 —— 删一个就把同 id 的兄弟项一起清掉。现在每条本地
  文件夹生成唯一 id（`local-<时间戳>-<序号>`），删除按**实例**进行，只在同 id 已无其它项时
  才清理该 id 的收藏。旧数据里的 `id='local'` 仍可正常解码，首次保存自然升级。
* 顺带修正安装包里 `.he264` 文件关联的拼写（应为 `.h264`）。

## v2.8.6

### 更新日志

* **短视频模式的按钮真的能点了（PC 上"退不出去"的根因）。** 退出按钮、右侧播放 / 截图 / 音量按钮、进度条都挂在外层手势层的**里面**，而手势层的单击识别器在抬手时抢先接受了竞技场 —— 按钮的识别器还没拿到裁决就被判负，点哪儿都变成"播放 / 暂停"。安卓有系统返回键兜底，所以只有 PC 表现为"短视频模式退不出去"。现在识别器按 Flutter 的约定等竞技场结算，命中更深的控件优先；短视频的按钮 / 进度条 / 失败重试卡片也挪到手势层外面（和主窗口一样是同级覆盖层），点画面本身仍然切播放，双击快进、拖动翻页都不变
* **PC 音量不再难调。** 滚轮在画面上直接调音量（`Ctrl` + 滚轮仍是缩放，一格约 4%，中央有指示条，400ms 合并落盘）；方向键一次 5%（`Shift` 微调 1%，手机仍是 1%）；音量面板 / 内联滑条的滚轮步进也从固定 2% 改成按位移折算。桌面窗口窄于 1200dp 时（两行布局，原来既没有内联滑条也没有硬件音量键）第二排补一个音量图标，点开就是完整滑条 —— 判定用 `isDesktop`，安卓那五个位置一个不动
* **右键 / 中键不再被当成点击。** 手势识别器默认接受所有按键：桌面端在画面上点右键会切播放 / 暂停，右键拖动还会把无边框窗口拖走或让进度跳一下。现在单击与拖动都只认主键
* **短视频模式在桌面上能拖窗口了。** 这个模式没有标题栏，无边框窗口之前既移不动也找不到窗口按钮 —— 顶部（返回按钮右侧）留了一条不可见的拖拽区，`Esc` / 左上角返回按钮先退出模式
* **外部打开的音频不再被当成视频。** `FileItem.type` 原来默认 `video`，而系统文件选择器 / 外部 Intent / 命令行 URL 这几条路都没传类型 —— 用「打开文件」选一首 mp3 得到的是一块黑屏（渲染的是没有画面轨的视频层，封面与音频界面都不会出现），还会被算进短视频模式与画中画。现在类型改为必填（漏传是编译错误），外部来源统一从文件名推断（`fileItemFromUri`，URL 先去掉 query / fragment；链接看不出扩展名时仍按视频）；老版本队列里没有 `type` 的记录按视频处理，行为不变
* **音频也会续播了。** 播放进度一直有写历史，恢复时却只认视频 —— 关掉「总是从头播放」之后，音乐 / 播客每次打开还是从头开始。现在音频同样按历史续播（距离结尾 5 秒内仍然从头）
* **启动时窗口不再跳一下。** 以前先用 1280×720 居中显示、首帧后 50ms 才挪到记忆的位置与大小，每次启动都能看到一次跳动。现在记忆的尺寸直接进建窗参数，位置与最大化在 `show()` 之前贴好（隐藏窗口上先摆位），首帧后那次改成幂等兜底
* **授予「所有文件访问」后不用再点一次。** 权限状态只在按钮回调里更新，而 Android 11+ 的授权在系统设置里完成，回到应用时没人重新读 —— 面板会一直停在"授予权限"上。现在回到前台补读一次状态并刷新列表
* **回归。** 新增 `pc_player_input_test`：退出按钮真的退出且不顺带切播放、点进度条是 seek、点画面仍然播放暂停、双击左侧只 seek、右键不切播放、鼠标纵向拖动仍然翻页、滚轮与 `Ctrl` + 滚轮分流、桌面两行布局有音量入口而手机没有。另加 `file_item_type_test`（类型推断 + 老 JSON 默认值）、`window_state_test`，并在 `playback_navigation_progress_test` 里补了音频续播用例 —— 完整 **339 项**测试通过。`flutter analyze` 无问题；外部打开的音频、启动窗口位置与权限刷新仍需真机复核

### Changes

* Make `PlayerTapGestureRecognizer` stop accepting the arena on pointer up and let the arena sweep decide, so deeper widgets (buttons, progress bar, retry card) win the tap; order it first among the gesture layer's own recognizers so a tap on the picture still beats drag / long press. Move the short-video buttons, progress bar and error card out of the gesture layer (siblings above it, like the main window). Tapping the picture still toggles playback, double-tap seeks and vertical drags page
* PC volume: wheel over the picture adjusts the volume (`Ctrl` + wheel still zooms, ~4% per notch, centre indicator, writes coalesced after 400 ms); arrow keys step 5% (1% with `Shift`, mobile stays at 1%); the volume panel / inline slider scale their wheel step by the scroll delta instead of a fixed 2%. A desktop window narrower than 1200 dp (two-row layout, previously no inline slider and no hardware keys) gains a volume icon on the second row that opens the full slider — gated on `isDesktop`, the Android five-slot row is untouched
* Restrict the tap and drag recognizers to the primary button: right / middle clicks on the picture no longer toggle playback, and a right-drag no longer moves the borderless window or seeks
* Short video mode gets an invisible drag strip at the top (right of the back button) so the borderless window can be moved on desktop; `Esc` / the back button still leave the mode first
* Infer the media type for externally opened items: `FileItem.type` is required at compile time now and `fileItemFromUri` derives it from the name (URL query / fragment stripped), so an mp3 picked through SAF or an external intent gets the audio UI instead of a black video surface; legacy queue JSON without `type` still decodes as video
* Resume audio as well as video — history was already written for both, only the restore was video-only; the last five seconds still start over
* Restore the remembered window size through `WindowOptions` and the position / maximised state before `show()`, so the window no longer flashes at 1280x720 first; the post-frame restore stays as an idempotent fallback, and restore / save now live in `window_state.dart`
* Re-read the Android "all files access" status when the app returns to the foreground: granting it in system settings no longer needs a second tap before the browser refreshes
* Regressions: new `pc_player_input_test` covers the exit button, progress-bar seek, tap-to-play, double-tap seek, secondary click, mouse paging, wheel vs `Ctrl` + wheel and the desktop-only volume entry, plus `file_item_type_test` (inference + legacy default), `window_state_test` and an audio-resume case in `playback_navigation_progress_test` — all **339** tests pass. `flutter analyze` clean; externally opened audio, window restore and the permission refresh still need a device run

## v2.8.5

### 更新日志

* **短视频翻页衔接更平稳。** 手势翻页在惯性动画停稳后统一切换播放，不再滑过半页就被队列同步强制吸附；取消和反向拖动不会提交放弃的中间页，已停稳的同页同步不再启动额外滚动。键盘和滚轮翻页保持可用。
* **减少旧画面闪现。** 槽位加载中、等待打开、出错或与页面不匹配时，用不透明黑底遮住残留画面，保持渲染器挂载；缺失槽位时不再借用其他视频画面。尚未就绪的媒体可能短暂显示黑底，不承诺所有设备完全无闪帧。
* **相邻页面提前准备。** 提前挂载相邻页面，减少滑动途中创建画面的工作；沿用三播放器池，不新增依赖。补充惯性、取消/反向拖动、外部导航、同页同步和画面遮罩回归，真实纹理呈现与帧时仍需设备验证。

### Changes

* Commit swipe navigation only after PageView settles, preserving its ballistic animation instead of snapping at the halfway crossing. Ignore abandoned pages and settled same-page echoes, while retaining keyboard and wheel navigation.
* Cover recycled, loading, failed or mismatched media with an opaque background while keeping its renderer mounted. Never borrow another slot's picture for a missing page; unready media can briefly show black.
* Mount adjacent pages before they enter view using the existing three-player pool. Add paging and renderer-lifetime regressions without changing dependencies. Native frame presentation and performance still require device validation.

## v2.8.4

### 更新日志

* **修复主模式切换视频无效。** 点击上一条/下一条后，旧条目的清理回调会取消刚启动的新装载。现在先完成旧清理，再启动仍有效的新条目装载；自动连播、键盘和播放列表选择共用此修复，保留重复文件条目的独立装载。
* **续播与保存绑定当前装载。** 新视频慢加载时不再向旧视频应用新历史进度，也不会把旧视频进度保存成新视频历史；只有对应文件及队列条目成功装载后才恢复或保存。同文件不同条目各自恢复一次，后续历史保存不会反复拉回进度。
* **修复同类清理时序。** 播放统计开关只清理自己创建的定时器，开启后可持续刷新；普通/短视频模式切换时，旧宿主不会清空新宿主的画中画状态回调。
* **回归与复核。** 新增队列导航、真实 hook/装载会话、慢加载续播、统计开关和画中画宿主替换回归，现有性能优化和依赖保持不变。原生播放与系统画中画仍需设备验收，见 [开发验证与 CI](docs/TESTING.md)。

### Changes

* Fix normal-mode previous/next navigation being cancelled by the previous entry's effect cleanup. Start the current load after cleanup, preserving stale-load cancellation and repeated queue entries. Completion, keyboard and queue selection share this load path.
* Restore or save history only for the matching successfully loaded file and queue entry, preserving an unopened item's history during slow navigation. Make restoration a single decision for each loaded entry.
* Keep statistics polling timers owned by their effect, and preserve the replacement host's PiP callback when the old host unmounts.
* Add navigation and lifecycle regressions without changing dependencies or removing the previous performance improvements. Native playback and system PiP still require device validation.

## v2.8.3

### 更新日志

* **短视频当前项优先。** 先完成当前项装载及现有视频输出就绪等待，再逐个装载相邻视频；同一槽位的装载和卸载串行执行，尚未开始的过期目标只保留最新一项。快速跳页优先使用无需等待的可复用槽位。
* **后台减少预载工作。** 非画中画进入后台时卸载相邻媒体，回到前台再补齐，保留当前视频的播放/暂停意图。生命周期处理不依赖后台已停止的界面帧；保留可复用播放器和视频输出，不等同于销毁整个播放器池。
* **大目录少做无用读取。** 浏览、搜索和队列扫描在读取本地元数据前筛除非媒体文件，目录仍可进入，封面查找保留完整列表。切换目录、刷新和关闭/重发搜索会取消旧扫描；WebDAV 请求主动终止，SAF 平台调用在返回后丢弃过期结果。
* **小幅减负。** 普通播放按队列/当前项缓存定位结果，避免进度更新反复遍历队列；Flutter 资源只包含运行时需要的透明图标，MSIX 安装图标继续保留。未新增依赖或裁剪媒体格式。
* **回归与审查。** 补充调度、后台禁帧、快速切换、清空队列保存和目录取消回归。真实解码器/纹理内存、弱网首帧与平台交互仍需设备验证，详见 [开发验证与 CI](docs/TESTING.md)。

### Changes

* Prioritize the active short-video load before serial adjacent preloads, coalesce pending targets, and serialize each slot's open/unload operations. Prefer immediately reusable slots for distant navigation.
* Unload adjacent media in the background outside PiP, restoring preloads on resume without changing the current playback intent. Lifecycle handling works without UI frames; reusable players and video outputs remain allocated.
* Filter non-media entries before local metadata I/O for browsing, search and queue scans, while retaining full listings for cover discovery. Cancel stale enumeration and WebDAV requests; discard stale SAF results after the platform call returns.
* Memoize normal-player queue lookup and exclude the packaging-only logo from Flutter runtime assets. No dependencies or media formats removed.
* Add scheduling, lifecycle, history and directory cancellation regressions. Native performance and platform checks remain required as documented in [testing notes](docs/TESTING.md).

## v2.8.2

### 更新日志

* **WebDAV 安全。** 凭据绑定协议、主机和端口，编辑连接后旧媒体地址不会收到新密码；新连接默认 HTTPS，明文 HTTP 需要显式确认，密码保留合法空白。原生网络播放显式开启并读回 TLS 验证设置。
* **状态和队列完整性。** 持久化操作等初始加载完成，文件替换保留恢复备份并通过 flush 暴露错误；Windows 旧目录迁移可重试且不覆盖新档。目录刷新只更新所属连接/目录，修复 Windows 路径变体、旧 FTP 坏条目、停止态、孤立存储引用和非 Windows 磁盘发现。
* **播放与手势。** 订阅后端错误，取消装载使旧任务失效；重复队列项各自重新装载；关闭前等待真实历史保存。修复慢 seek 的过期续播、共享预览残留、多指中断、短视频队列替换暂停、反向翻页及音量异步退出。
* **更新与 CI。** 便携更新绑定已确认版本与 SHA-256，校验 ZIP 路径、备份覆盖文件并尝试失败回滚；未能启动脚本时保持应用运行。CI 固定 Action 提交和发布 SHA，PR 不使用签名密钥，签名配置安全转义；本地轻量验证与真机边界见 [开发验证与 CI](docs/TESTING.md)。

### Changes

* Bind WebDAV credentials to the configured origin, default to HTTPS with explicit HTTP consent, preserve password whitespace, and verify native TLS settings.
* Protect asynchronous state loading and recoverable persistence; scope playlist refresh to its source directory and connection, normalize Windows local paths, and repair legacy decoding and storage references.
* Cancel stale playback/seek tasks, surface backend errors, await history writes, and fix repeated entries, multi-touch cancellation and short-video pool/navigation/volume lifetimes.
* Bind portable updates to a release URL and SHA-256 with backups and rollback; harden CI signing and immutable action/commit references. Native device checks remain required as documented in [testing notes](docs/TESTING.md).

## v2.8.1

### Changelog

* **Both control-bar rows now hold five slots.** Phones / tablets: transport (shuffle / previous / play / next / repeat) on top, and fit / storage / queue / short video / more below — fit and short video only take their slot when there is something to act on (audio has no fit, a queue with no video has no short video). Volume gave up its slot: touch already has the right-edge swipe and the hardware keys, and the full slider is one tap away under **More → Volume**. The desktop row is unchanged (transport + fit / rate / volume + slider + queue / fullscreen / more), so its **More** keeps storage and short video and gains no volume entry. The two sides are complements, decided from the same width the bar lays itself out with — a system floating window cannot end up with two storage entries and no way to reach the volume
* **The volume panel is a normal dialog now.** The old one came from the `popover` package, which wraps its contents in a **legacy** `Material`; `material_ui`'s Slider asserts `debugCheckHasMaterial`, and the compatibility bridge in `main()` only maps theme and localizations, so debug builds threw `No Material widget found` the moment the panel opened. `showVolumeDialog` uses `AlertDialog`: the Material and the theme are the ones the rest of the app already uses, and the hand-rolled `shadow: []` opt-out leaves with the package
* **Tests.** `control_bar_layout_test` pins the second row as fit → storage → queue → short video → more and asserts volume is no longer on the bar; `control_bar_more_menu_test` pins the sheet's new order (no storage, volume in its place), opens **More → Volume** to check the dialog really carries the slider, and keeps the wide two-level menu on storage plus short video

### 更新日志

* **两排控制栏现在都是五个位置。** 手机 / 平板：上排是随机 / 上一个 / 播放 / 下一个 / 循环，下排是画面适配 / 存储 / 队列 / 短视频 / 更多 —— 画面适配与短视频只在真有对象可作用时占位（纯音频没有画面适配，队列里没有视频就没有短视频）。音量让出了自己的位置：触屏上有右侧上下滑和系统音量键，完整滑条在「更多 → 音量」里一步可达。桌面单行不变（传输键 + 画面适配 / 倍速 / 音量 + 进度条 + 队列 / 全屏 / 更多），所以那边的「更多」保留存储与短视频、不新增音量入口。两边互为补集，判定用的是控制栏排版时的同一个宽度 —— 系统小窗里不会出现两个「存储」却找不到音量
* **音量面板换成普通对话框。** 旧面板来自 `popover` 包，它把内容塞进一颗**旧版** `Material`；`material_ui` 的 Slider 会 `debugCheckHasMaterial`，而 `main()` 里的兼容桥只映射主题与本地化，debug 下点开就断言 `No Material widget found`。`showVolumeDialog` 用 `AlertDialog`：Material / Theme 与全应用一致，包里那套手写的 `shadow: []` 也随依赖一起删掉
* **测试。** `control_bar_layout_test` 钉住第二排是 画面适配 → 存储 → 队列 → 短视频 → 更多，并断言音量已不在栏上；`control_bar_more_menu_test` 钉住 sheet 的新顺序（没有存储、音量补位），真的点开「更多 → 音量」确认弹出的是带滑条的对话框，宽屏两级菜单则仍然保留存储与短视频

## v2.8.0

### Changelog

* **One set of UI primitives instead of five copies.** `panel.dart` owns the panel chrome (48 dp header, hairline divider, grouped section, opaque surface, empty state); `setting_row.dart` owns the one-line setting row; `media_row.dart` owns the media row. Settings is a single page (General → Play → About) that sizes to its content — the four tabs and the second title bar at the bottom are gone, and the license list moved behind one row. The five pick-one dialogs (language / theme / long-press speed / orientation / rate) collapsed into `showChoiceDialog` (checkmark list, no Cancel). Every popup is opaque and unblurred: `BackdropFilter` is gone
* **The first screen was a control bar that could not do anything.** With no media the player showed 00:00 / 00:00, a play button that did nothing, greyed shuffle / repeat and a row of tools. `EmptyPlayer` replaces it with one white **Open file**, one **Open link**, and a bottom row of **Storage / History / Settings**. `ControlsOverlay` gained `showControlBar`; the title bar stays, the bar does not
* **The control bar lost its second-row toolbox.** Phones / tablets now show exactly four tools: fit / volume / queue / more. Refresh playlist, orientation, short video, audio track, storage and rate moved into **More**. The desktop row is transport + fit / rate / volume + slider + queue / fullscreen / more
* **More is a bottom sheet on narrow screens, a two-level menu on wide ones.** Under 600 dp: a modal sheet with four `PanelSection` groups, a drag handle and a close button. At 600 dp and above: a `MenuAnchor` with four `SubmenuButton`s (Open / Picture / Playback / App); the submenu carries the shortcuts and current values. Both render the same `_MoreGroup` / `_MoreAction` data, so an entry cannot exist in one and not the other. The context-menu key opens whichever is mounted through `openMoreMenu`
* **Refresh playlist has one feedback path.** The scan stays pure logic in `utils/refresh_play_queue.dart`; the snack bar moved to `widgets/refresh_playlist_action.dart` (with a re-entry guard) so `utils` no longer imports Material. The old control-bar button and its spinner are gone
* **Short video speaks the same language.** One-line 14 px title, one 12 px tabular index / time line, a progress bar inset 16 dp with no thumb shadow, 44 dp action buttons with 20 px icons, and a volume indicator card (12 dp radius, icon + percentage + a 120×3 bar). The playback-error retry is the same white filled button as the empty state
* **Smaller clean-ups.** The player title bar no longer carries a 32 px logo; the filename is 14 px medium. WebDAV's HTTPS checkbox became a Switch and only follows the 80 / 443 ports. The theme owns the hairline divider and the 16 dp dialog shape
* **Tests.** `ui_cleanliness_test` pins the one-line settings, Switch-not-Checkbox, the choice dialog, the empty state and the NaN / 100% progress rules. `control_bar_layout_test` pins the four-tool row; `control_bar_more_menu_test` pins the sheet order and the two-level menu. Seven files deleted, seven added; `flutter analyze` clean, 248 tests pass

### 更新日志

* **一套 UI 原语，不再各写五份。** `panel.dart` 管面板骨架（48dp 标题栏、发丝分隔线、分组底板、不透明面板、空状态）；`setting_row.dart` 管单行设置项；`media_row.dart` 管媒体行。设置合并成一页（通用 → 播放 → 关于），面板按内容收缩 —— 四个页签和底部第二条标题栏都没了，开源库收成关于页的一行。五个“选一个”的对话框（语言 / 主题 / 长按倍速 / 屏幕方向 / 倍速）合并成 `showChoiceDialog`（右侧对勾，没有取消按钮）。所有浮层改成不透明、无模糊，`BackdropFilter` 全部移除
* **第一屏不再是一条什么都做不了的控制栏。** 没有媒体时，以前会显示 `00:00 / 00:00`、按了没反应的播放键、置灰的随机 / 循环和一排工具。现在换成 `EmptyPlayer`：一个白色**打开文件**、一个**打开链接**，底部是**存储 / 历史 / 设置**。`ControlsOverlay` 新增 `showControlBar`：标题栏保留，控制栏不出现
* **控制栏去掉第二排工具箱。** 手机 / 平板只剩四个：画面适配 / 音量 / 队列 / 更多。刷新播放列表、横竖屏、短视频、音轨、存储、倍速全部收进「更多」。桌面单行是传输键 + 画面适配 / 倍速 / 音量 + 进度条 + 队列 / 全屏 / 更多
* **「更多」窄屏是底部 sheet，宽屏是两级菜单。** 600dp 以下：带拖拽把手和关闭按钮的底部 sheet，四块 `PanelSection` 分组。600dp 及以上：`MenuAnchor` + 四个 `SubmenuButton`（打开 / 画面 / 播放 / 应用），二级里带快捷键和当前值。两种呈现共用同一份 `_MoreGroup` / `_MoreAction` 数据，不会出现“手机有、桌面没有”。右键菜单键通过 `openMoreMenu` 打开当前那一套
* **刷新播放列表只有一条反馈路径。** 回扫是纯逻辑（`utils/refresh_play_queue.dart`），反馈收进 `widgets/refresh_playlist_action.dart`（带连点保护）—— utils 不再 import material；原来的控制栏按钮和它的转圈一起删掉
* **短视频换成同一套语言。** 标题一行 14px；序号与时间合成一行 12px 等宽数字；进度条左右内缩 16dp、圆点不再带阴影；操作按钮 44dp、图标 20px；音量指示器是 12dp 圆角深色卡片（图标 + 百分比 + 120×3 进度条）。播放失败的「重试」也换成与空状态一致的白色实心按钮
* **一些顺手的清理。** 播放器标题栏不再放 32px logo，文件名 14px medium。WebDAV 的 HTTPS 复选框改成 Switch，只在 80 / 443 端口之间跟随。主题层统一了发丝分隔线与 16dp 对话框圆角
* **测试。** `ui_cleanliness_test` 钉住单行设置、Switch 不是 Checkbox、选择器、空状态、进度 `NaN` / 100%；`control_bar_layout_test` 钉住四按钮工具栏；`control_bar_more_menu_test` 钉住 sheet 顺序与两级菜单。删 7 个文件、加 7 个；`flutter analyze` 干净，248 个测试全部通过

## v2.7.0

### Changelog

* **Picture-in-picture, behind a switch.** Settings → Play → Picture-in-picture (off by default) enables two things: the **More → Picture-in-picture** entry and, on Android, leaving the app while a video plays puts it in a system PiP window. The switch is only rendered when the platform can actually do it — Android needs API 26 plus `FEATURE_PICTURE_IN_PICTURE`, desktop always can (it is our own mini window), iOS has no implementation and therefore no switch. A switch that does nothing is worse than no switch
* **The Android side talks to the platform, it does not re-implement it.** `MainActivity` gained a `iris/picture_in_picture` channel: `isSupported`, `setAutoEnter` (armed from Dart with the current aspect ratio) and `enter`. API 31+ arms `PictureInPictureParams.setAutoEnterEnabled` so the system animates into PiP on Home / gesture-nav itself; 26–30 fall back to `onUserLeaveHint`, because that is the last moment the activity is still resumed. `onPictureInPictureModeChanged` is the only source of truth for the UI — Flutter never assumes it entered
* **Only arm while a video is actually playing.** Paused, audio-only, short-video mode and playback errors all disarm (`shouldArmAutoPictureInPicture`). A frozen frame in a 240 dp always-on-top window is worse than simply going to the background, and short-video mode swaps players while its aspect keeps changing. An open dialog or popup disarms it as well: those are routes inside the same window, so Home would put a shrunken settings page into the PiP window instead of the picture
* **Aspect ratio is clamped before it reaches `PictureInPictureParams`.** Android accepts 1:2.39 – 2.39:1 and throws `IllegalArgumentException` outside it; 2.4:1 scope films and videos whose SAR leaks into the ratio cross that line. `resolvePictureInPictureAspect` clamps once and is shared by the native params, the desktop mini window and the tests, so the three cannot drift
* **Desktop gets a real mini window.** There is no PiP protocol on Windows / Linux / macOS, so the same window is shrunk to a 420 dp always-on-top window anchored to the bottom-right of the *current* screen, at the video's aspect ratio (`computePictureInPictureBounds`). Entering stores bounds, minimum size, always-on-top, maximised and fullscreen state and restores every one of them on exit; dragging the picture moves the window (the frame is borderless and the title bar is hidden), a hover button and `Esc` leave it
* **The mini window does not poison the remembered window state.** `saveCurrentWindowState` refuses to write while PiP is active, and `useResizeWindow` stops applying the video aspect ratio — otherwise quitting from a PiP window would make the app open at 420 dp next launch, and auto-resize would inflate the mini window back to a normal one
* **Inside the mini window the normal controls are gone, deliberately.** Ten 48 dp buttons in a 240 dp window is not a control bar. The title bar, control bar, mini progress, stats, gesture layer and the Android "press back again" pill are all skipped; `PictureInPictureOverlay` keeps only tap-to-play/pause (Android's PiP chrome has no play button) and, on desktop, drag plus the exit affordance
* **`PictureInPicture` is resolved once at startup**, not per build: `main()` probes the platform and stores the answer in `globals.pictureInPictureSupported`; the settings tile and the More entry both read it. The channel handler is installed there too, so a PiP window that is entered before the player mounts is not lost
* **Tests: the rules that can be computed here.** `picture_in_picture_test.dart` pins the aspect clamp, the arm/disarm truth table, and that the mini window lands inside the work area for 7 ratios × 3 screens (including a screen at negative X); `picture_in_picture_settings_test.dart` pins the switch's visibility, its state binding and the More entry appearing only when the switch is on. The rules are covered; the native window itself (Android PiP, desktop window manager) cannot be exercised from this sandbox and still needs a real-device run

### 更新日志

* **画中画，收在一个开关后面。** 设置 → 播放 → 画中画（默认关闭）打开后同时启用两件事：**更多 → 画中画** 入口，以及 Android 上"正在放视频时离开应用自动进系统小窗"。开关只在平台真的支持时才出现 —— Android 要 API 26 + `FEATURE_PICTURE_IN_PICTURE`，桌面恒可（那是应用自己的小窗），iOS 没实现所以没有开关。留一个点了没反应的开关，比不给入口更糟
* **Android 侧只对接平台，不自己造轮子。** `MainActivity` 新增 `iris/picture_in_picture` 通道：`isSupported`、`setAutoEnter`（由 Dart 带着当前宽高比来武装）、`enter`。API 31+ 用 `PictureInPictureParams.setAutoEnterEnabled`，按 Home / 上滑时由系统自己带过场动画进小窗；26–30 回落到 `onUserLeaveHint`，那是 Activity 还处于 resumed 的最后一刻。`onPictureInPictureModeChanged` 是界面状态的唯一来源 —— Flutter 侧不假设"点了就进去了"
* **只在真放视频时武装。** 暂停 / 纯音频 / 短视频模式 / 播放失败都会解除（`shouldArmAutoPictureInPicture`）。一个冻在 240dp 置顶小窗里的画面比直接切后台更难受，而短视频模式会换播放器、宽高比也一直在变。开着对话框 / 播放队列 / 设置时同样解除 —— 那些都是同一个窗口里的路由，按 Home 会把缩小版设置页塞进小窗，而不是画面
* **宽高比在到达 `PictureInPictureParams` 之前就夹好。** Android 只接受 1:2.39 – 2.39:1，越界直接 `IllegalArgumentException`；2.4:1 的宽银幕、以及 SAR 混进比例的片子都会踩线。`resolvePictureInPictureAspect` 夹一次，原生参数、桌面小窗和测试共用同一份规则，三处不会各走各的
* **桌面端是一个真的小窗。** Windows / Linux / macOS 没有画中画协议，所以同一个窗口被缩成 420dp 的置顶小窗，贴着**当前屏幕**右下角，比例取视频比例（`computePictureInPictureBounds`）。进入前把窗口尺寸、最小尺寸、置顶、最大化、全屏各抄一份，退出时逐项还原；拖画面就是拖窗口（无边框且隐藏了标题栏），悬停按钮和 `Esc` 都能退出
* **小窗不会污染"记住窗口大小"。** 画中画期间 `saveCurrentWindowState` 拒绝写盘、`useResizeWindow` 也不再套画面比例 —— 否则从小窗里退出应用，下次就会以 420dp 开场；自动调整比例则会把小窗重新撑回普通窗口
* **小窗里刻意没有常规控件。** 240dp 宽里排十个 48dp 按钮不叫控制栏。标题栏、控制栏、迷你进度、统计、手势层、Android 的"再次返回退出"提示全部跳过；`PictureInPictureOverlay` 只留轻点播放 / 暂停（Android 的系统小窗自带控件里没有播放键）以及桌面端的拖动和退出按钮
* **画中画能力只在启动时探测一次**，不在 build 里反复问原生：`main()` 把结果写进 `globals.pictureInPictureSupported`，设置项和「更多」入口都读它。通道回调也在那里挂好，进入小窗早于播放页挂载时状态也不会丢
* **测试：能在这里算的规则都钉住了。** `picture_in_picture_test.dart` 钉住宽高比夹取、武装 / 解除的真值表，以及 7 种比例 × 3 块屏幕（含 X 为负的副屏）下小窗都落在工作区内；`picture_in_picture_settings_test.dart` 钉住开关的可见性、状态绑定，以及「更多」入口只在开关打开时出现。规则本身都有断言；原生小窗（Android PiP / 桌面窗口管理器）在这个沙箱里跑不了，仍需真机验证

## v2.6.9

### Changelog

* **No more drop shadows on any surface.** Every floating thing in the player — the more menu, dialogs, the snack bar, bottom sheets, the volume popover — used to carry the Material shadow, and in a MIUI / HyperOS floating window that shadow lands right on the picture: the window is small, the content is bright, and the grey halo around a 200 dp menu is more visible than the menu itself. Shadows are now switched off **in the theme**, not call site by call site: the real source is `ColorScheme.shadow` (each M3 overlay component reads it in its own defaults — the more menu's is `shadowColor => _colors.shadow`), so a single transparent value there covers all of them, including the dynamic-colour and OLED-black variants that replace the whole colour scheme. `elevation` is also pinned to 0 on dialogs, snack bars, bottom sheets and pop-up menus, and the volume popover's own `BoxShadow` is dropped
* **Verified by pixels, not by config.** `overlay_no_shadow_pixels_test.dart` renders a menu over pure white, reads the raster and measures the darkest pixel in the band just outside the menu: it must stay above 0.97. The same measurement runs against a stock theme as a control and **has to** find a shadow (it reads 0.78), so the passing case cannot be a blind detector. `theme_no_shadow_test.dart` pins the theme fields for light / dark / dynamic colour / pure black
* **The control bar no longer overflows in a floating window.** It read its width from `MediaQuery`, i.e. the *window*, while laying out inside whatever box it was actually given — in a floating window, split screen or sidebar those differ, and the tool row was arranging ten buttons into 512–639 dp: 608 dp of content, guaranteed overflow (128 dp of it stripped in release builds). Width now comes from `LayoutBuilder`'s own constraints, with the window width only as a fallback for unbounded cases. Re-measured across every width from 320 to 1280 dp, both as a plain box and as a narrow box inside a wide window: no overflow at any of them, and the play button still sits at exactly 0.00 dp from the bar's centre
* **LayoutBuilder is not a hook context.** The store subscriptions and `useMemoized` calls stayed in `build`; only the width decision moved inside the builder. Calling hooks there trips `Hooks can only be called from the build method` on the first frame
* **Two things the first cut of this release got wrong, found by review.** The new pixel test read its font from a hard-coded `/opt/flutter/...` path — that is this sandbox's Flutter, not CI's `hostedtoolcache` one, so `flutter test` fails on the first runner with `PathNotFoundException` before a single assertion runs. The font is not needed at all: the measurement reads the blank band *outside* the menu, so Ahem is fine; the loader is gone. And the claim "shadows are off everywhere" missed `DropdownButton`: its menu paints `kElevationToShadow[elevation]`, a literal black `BoxShadow` that never consults `ColorScheme.shadow`, so the theme layer could not touch it (measured: darkest pixel below the menu 0.604, identical to the stock theme). The three dropdowns in the playback settings now pass `elevation: 0`, and a third pixel test measures that band too — it reads 1.000 against 0.604 for the un-fixed control

### 更新日志

* **所有浮层都不再投影。** 播放器里的浮层 —— 「更多」菜单、对话框、提示条、底部弹层、音量浮窗 —— 都带着 Material 的阴影，在 MIUI / HyperOS 的小窗里那条阴影正好压在画面上：窗口小、内容亮，200dp 的菜单周围糊一圈灰边，比菜单本身还显眼。现在阴影**在主题层**关掉，而不是逐处写 `elevation: 0`：真正的来源是 `ColorScheme.shadow`（M3 每个浮层组件在自己的 defaults 里各取一遍，「更多」菜单那处就是 `shadowColor => _colors.shadow`），在那一个值上设成透明就能全覆盖，包括会整体替换配色的动态取色与 OLED 纯黑。同时把对话框 / 提示条 / 底部弹层 / 弹出菜单的 `elevation` 钉成 0，音量浮窗自带的 `BoxShadow` 也去掉
* **验的是像素，不是配置。** `overlay_no_shadow_pixels_test.dart` 在纯白底上弹一个菜单，读回位图，量菜单外侧那条带子里最暗的像素：必须高于 0.97。同一套测量还会跑一遍原生主题作为对照，而且**必须**测出阴影（读数 0.78）—— 否则"通过"可能只是检测器不灵敏。`theme_no_shadow_test.dart` 则钉住浅色 / 深色 / 动态取色 / 纯黑四种主题的字段
* **控制栏在小窗里不再溢出。** 它以前从 `MediaQuery` 取宽度（也就是**窗口**宽度），却排在实际拿到的那块盒子里 —— 小窗、分屏、侧边栏里两者并不相等，于是 512–639dp 这一段会把十个按钮排进 608dp 的内容宽度，必然溢出（release 下直接被裁掉 128dp）。现在宽度取自 `LayoutBuilder` 的自身约束，只有约束无界时才回落到窗口宽度。320–1280dp 每一档都复测过（既当普通盒子，也当"宽窗口里的窄盒子"），全部无溢出，播放键仍然精确落在控制栏中心（偏差 0.00dp）
* **`LayoutBuilder` 的不是 hook 上下文。** store 订阅与 `useMemoized` 仍留在 `build` 里，只有"用哪个宽度排"这一件事进了 builder —— 在 builder 里调 hook 会在第一帧就触发 `Hooks can only be called from the build method`
* **上面两处是这版第一次没做对、复审时抓出来的。** 新的像素测试把字体路径写死成 `/opt/flutter/...` —— 那是本沙箱的 Flutter，不是 CI 的 `hostedtoolcache`，`flutter test` 会在一行断言都没跑之前就 `PathNotFoundException`。而这个字体根本不需要：量的是菜单**外侧**那条空白带，Ahem 方块字完全够用，加载器已删。另一处是「所有浮层都不再投影」这句话漏了 `DropdownButton`：它的菜单画的是 `kElevationToShadow[elevation]`，一个写死的黑色 `BoxShadow`，根本不读 `ColorScheme.shadow`，主题层管不到（实测菜单下方最暗像素 0.604，与原生主题完全一致）。播放设置里的三个下拉现在都传 `elevation: 0`，第三条像素测试盯住这条带子 —— 修复后读数 1.000，未修复是 0.604

## v2.6.8

### Changelog

* **A self-review of v2.6.7, and the play button is provably centred.** Measured at 320 / 360 / 411 / 600 / 900 / 1024 dp with 1, 2 and 5 queue items: the offset from the bar's centre is **0.00 dp** in every case — including the single-item queue, where previous / next collapse into zero-width slots and `spaceEvenly` still lands the play button on the middle of five. `control_bar_layout_test.dart` asserts it (plus shuffle / repeat symmetry around the centre), so adding a sixth button to that row can no longer quietly push it off-centre
* **Refresh no longer writes when the folder did not change.** The scan used to call `store.update` unconditionally: one JSON write plus one full control-bar rebuild for a tap that found nothing new. The merge result is now compared with the live state (order, `index`, `FileItem` identity) and skipped when identical
* **The refresh path has a real-filesystem test.** `refresh_play_queue_io_test.dart` scans a temporary folder: a new file is appended, a non-media file never enters the queue, a deleted file drops out and the current index falls back to the nearest surviving entry, and a no-op scan emits no state change at all. The pure merge rules stay in `refresh_play_queue_test.dart`; this one covers what a pure test cannot see (folder inference, storage lookup, sorting)
* **Docs: the sandbox note in README was stale.** It still said `dl.google.com` was unreachable. Since the 2026-11-08 re-test the Google endpoints answer again and what actually breaks is the transparent proxy — the note now describes that instead of a dead mirror

### 更新日志

* **对 v2.6.7 做了一轮自查，播放键的居中现在是量出来的。** 在 320 / 360 / 411 / 600 / 900 / 1024dp 下，用 1 / 2 / 5 条队列实测：与整条控制栏中心的偏差恒为 **0.00dp** —— 包括只有一条时「上一个 / 下一个」退化成零宽占位、`spaceEvenly` 仍把播放键放在五个槽位正中的那一档。`control_bar_layout_test.dart` 已把这条（以及随机 / 循环两侧对称）写成断言，以后往第一排加第六个按钮也不会悄悄把它挤偏
* **目录没变时刷新不再写状态。** 以前不管扫到有没有新东西都会走一次 `store.update`：一次 JSON 落盘 + 一次整条控制栏重建。现在合并结果会和当前状态比一遍（顺序、`index`、`FileItem` 实例），完全一样就跳过
* **刷新这条路径补了真实文件系统的测试。** `refresh_play_queue_io_test.dart` 扫一个临时目录：新增文件追加到末尾、非媒体文件不进队列、删除的文件被移除且当前项落到最近的存活条目、目录没变时一次状态变更都不发。纯合并规则仍在 `refresh_play_queue_test.dart`，这里补的是纯函数看不见的那一段（目录反推、存储查找、排序）
* **文档：README 里的沙箱说明过期了。** 它还写着「`dl.google.com` 不通」。2026-11-08 复测后 Google 系域名已恢复可达，真正会坏的是那层透明代理 —— 现在改成描述这件事，而不是一个已经不成立的结论

## v2.6.7

### Changelog

* **The control bar lost two buttons and gained two.** Stop and the zoom magnifier are gone from the bottom bar. Stop was "pause + clear the queue" — one tap away from a state you rarely want, and `Ctrl + C` still does it. Zoom already has two gestures (pinch, `Ctrl` + wheel); its precise panel moved to **More → Zoom**, which shows the current percentage on the right. The freed slots went to a **one-tap landscape / portrait toggle** (second from the right, just before the more button) and a **refresh playlist** button
* **Refresh playlist rescans the folder without rebuilding the queue.** Existing entries keep their order, their `index` and even their `FileItem` instance; files that disappeared are dropped, files added since the last scan are appended. Keeping the instance is what makes it safe: the engine re-opens a file when the `FileItem` changes, so a naive rebuild would restart whatever you are watching. Single links, lone SAF picks and unreadable folders change nothing and answer with a snack bar instead
* **Manual zoom now snaps back at 100%.** Pinch, `Ctrl` + wheel and the zoom panel share one landing rule: within ±3% of 1.0 the value snaps to *exactly* 1.0, so getting back to the original size no longer means fighting the gesture. The dead band is deliberately narrower than the panel's 5% step — otherwise `+` from 100% would be swallowed by the magnet, and `video_view.dart`'s `zoom != 1.0` check gets a clean 1.0 instead of 0.99
* **The tool row stays one row at every phone width.** Seven buttons at 360 dp leave 8 px once Material's 48 dp tap targets are counted, so below 420 dp that row drops to the 40 dp minimum (icon size unchanged), and the audio-track / storage entries move into the more menu from 512 dp instead of 448 dp. Button order (orientation second from the right), the removed buttons and every width from 320 to 1280 dp are pinned by `control_bar_layout_test.dart`; the zoom snap by `zoom_snap_test.dart`

### 更新日志

* **控制栏去掉两个按钮，加回两个。** 底部栏不再有「停止」和放大镜。停止本质是「暂停 + 清空队列」，手指一滑就会误触到不想去的状态，`Ctrl + C` 仍然保留；缩放本来就丢给了双指和 `Ctrl + 滚轮`，精确面板收进 **更多 → 缩放**，右侧显示当前百分比。腾出的位置给了一键 **横竖屏切换**（倒数第二个，紧挨「更多」）和 **刷新播放列表**
* **刷新播放列表只回扫目录，不重建队列。** 现有条目保留顺序、`index`，连 `FileItem` 实例都不换；目录里消失的被移除，新出现的追加到末尾。保留实例才是安全的关键：引擎认的是 `FileItem` 是否变化，粗暴重建会把正在看的片子从头重开。在线链接、单个 SAF 文件、读不到的目录一律不动队列，只回一个提示
* **手动缩放会在 100% 处吸附。** 双指、`Ctrl + 滚轮`、缩放面板共用同一条落点规则：距 1.0 在 ±3% 以内就贴成**精确的** 1.0，不用再和手势较劲才能回到原始大小。死区刻意窄于面板的 5% 步进 —— 否则从 100% 按「+」会被磁吸吃掉；`video_view.dart` 里 `zoom != 1.0` 的判断也因此拿到干净的 1.0，而不是 0.99
* **第二排在所有手机宽度下都保持一行。** 360dp 下并排 7 个按钮，扣掉 Material 默认 48dp 点击区只剩 8px，所以 420dp 以下这一排收成 40dp 下限（图标大小不变），音轨 / 存储的收起线从 448dp 提到 512dp。按钮顺序（横竖屏是倒数第二个）、已移除的按钮，以及 320–1280dp 每一档宽度都由 `control_bar_layout_test.dart` 钉住；缩放的磁吸由 `zoom_snap_test.dart` 钉住

## v2.6.6

### Changelog

* **The "more" menu is grouped by job instead of accreting.** Fifteen entries used to sit in one flat list — opening a file, rotating the picture and quitting the app all looked alike, and nothing was where you would look twice. They are now four groups with dividers: open content (file / link / storage), picture and orientation (screenshot / rotate / screen orientation / fullscreen), playback and queue (speed / audio track / short video / stats), and app (shortcuts / history / settings / exit). Settings and exit stay at the bottom, where the thumb expects them
* **Empty groups leave no holes.** Every entry keeps its own show condition (compact window, video only, desktop only …), so a divider is only inserted when both neighbouring groups actually have something in them — an audio-only queue on a phone does not sprout stray separators
* **The test reads the rendered order, not the source order.** `control_bar_more_menu_test.dart` opens the menu at 360 dp and asserts y positions: the four groups in sequence, and exactly three dividers for four non-empty groups

### 更新日志

* **「更多」菜单改成按用途分组，不再一路平铺。** 15 项原来挤在一个平列表里：打开文件、旋转画面、退出应用长得一模一样，想找的东西总不在你以为的位置。现在分四组加分隔线：打开内容（文件 / 链接 / 存储）、画面与方向（截图 / 旋转 / 屏幕方向 / 全屏）、播放与队列（倍速 / 音轨 / 短视频 / 统计）、应用（快捷键 / 历史 / 设置 / 退出）。设置与退出留在最底部，符合拇指习惯
* **空组不占位。** 每一项仍然保留自己的显示条件（窄屏 / 仅视频 / 仅桌面…），分隔线只在相邻两组都有内容时才插 —— 手机上只放音频时不会冒出孤立的分隔线
* **测试断言的是渲染结果，不是代码结构。** `control_bar_more_menu_test.dart` 在 360dp 宽度下打开菜单，按 y 坐标验证四组顺序，以及「四组非空 → 恰好三条分隔线」

## v2.6.5

### Changelog

* **Screen orientation is out of the settings basement.** It used to sit four levels deep (more menu → settings → playback → screen orientation). The same three choices — device / landscape / portrait — now open one level down, from the more menu, with the current value shown on the right. Nothing new behind it: it edits the same persisted field, so the two entries cannot disagree
* **Correction to v2.6.4.** That release described the landscape switch as a new capability. It was not: `ScreenOrientation` has existed since the upstream `feat: add screen orientation option`, and v2.6.4 only added a menu shortcut. The same release also listed `resizeableActivity="true"` as if it changed behaviour — it is an explicit declaration of the value that `targetSdk 36` already defaults to. The one-tap landscape switch from v2.6.4 is replaced by this entry, which covers all three choices instead of only landscape

### 更新日志

* **屏幕方向从设置里提出来了。** 它原来埋在「更多 → 设置 → 播放 → 屏幕方向」四层之下；现在在「更多」菜单里往下走一层就能选，右侧显示当前值。设备 / 横向 / 纵向三个选项与原来完全一致，改的还是同一份持久化设置，两个入口不会各说各话
* **更正 v2.6.4 的说法。** 那一版把「横屏」写成了新增能力，其实 `ScreenOrientation` 从上游 `feat: add screen orientation option` 起就有，v2.6.4 只是加了个菜单入口；同一版把 `resizeableActivity="true"` 也写成了行为改动，它只是把 `targetSdk 36` 的默认值显式写出来。v2.6.4 那个只覆盖横向的一键开关由本版这个入口取代，三个选项都在

## v2.6.4

### Changelog

* **Landscape mode, one tap away.** The "more" menu now has a **Landscape mode** switch: it locks the activity to landscape so MIUI / HyperOS system floating windows (小窗) and split screen lay the video out horizontally instead of squeezing it into a portrait strip. The check mark shows whether it is on
* **It is the same switch as Settings → Playback → Screen orientation.** Both entry points read and write one field in the persisted settings, so nothing can drift out of sync — and because it is the same field, turning it off returns to whatever you had before, including a deliberate "Portrait" choice, instead of hard-coding "follow the device"
* **Floating windows resize without restarting playback.** `MainActivity` now declares `resizeableActivity="true"` explicitly. Combined with the existing `configChanges` (orientation / screenSize / smallestScreenSize / screenLayout) a window resize never recreates the activity, so the decoder and the video texture survive the transition

### 更新日志

* **横屏模式，一键切换。** 「更多」菜单新增 **横屏模式** 开关：锁定横屏后，MIUI / HyperOS 的系统小窗与分屏会按横向铺开视频，而不是把画面挤成一条竖窗。右侧打勾表示当前已开启
* **它和「设置 → 播放 → 屏幕方向」是同一个开关。** 两个入口读写同一份持久化设置，不会出现两套状态打架；也正因为是同一个字段，关闭横屏时会回到开启前的方向（包括你特意选过的「纵向」），而不是写死"跟随设备"
* **小窗改尺寸不再重启播放。** `MainActivity` 显式声明 `resizeableActivity="true"`，配合原有的 `configChanges`（orientation / screenSize / smallestScreenSize / screenLayout），窗口尺寸变化不会重建 Activity —— 解码器与视频纹理都能跨过这次切换

## v2.6.3

### Changelog

* **Swipe-to-seek now travels a mainstream distance.** A horizontal drag used to move 1 second per 3 logical pixels, so a full screen width was worth barely two minutes and you had to swipe over and over to get anywhere. The mapping is now **one screen width = the clip length, capped at 6 minutes**: short clips scrub proportionally (a 30-second clip fills one screen, as YouTube / Shorts do), anything 6 minutes or longer gets the full 6-minute span per screen. That is the amplitude PanelFM has on a 1080p phone — it divides by 3 *physical* pixels per second, i.e. 1080 px ≈ 6 minutes, while IRIS was dividing by 3 *logical* pixels (393 dp ≈ 2.2 minutes), a third of the range for the same gesture
* **The span follows the screen, not the pixel count.** Amplitude is expressed as "one screen width = N seconds", so a tablet, a wide desktop window and a phone all need the same proportional swipe — and the short-video mode no longer jumps to the end of a clip from a small nudge
* **Both modes, one rule.** Main player and short video share the gesture layer, so both got the new amplitude; the progress bars are absolute-position controls and are unaffected

### 更新日志

* **横滑 seek 改为主流的幅度。** 以前 3 **逻辑**像素走 1 秒 —— 一屏宽只值两分钟出头，想去到片尾得来回滑好几次。现在按「**一屏宽 = 片长，最长 6 分钟**」换算：短片按比例（30 秒的片段正好一屏宽走完，与 YouTube / 短视频一致），6 分钟以上的片子每屏宽 6 分钟 —— 这正是 panelFM 在 1080p 手机上的实机幅度（它按 3 **物理**像素 = 1 秒，一屏 1080px ≈ 6 分钟；IRIS 此前把同一个数字用在逻辑像素上，393dp 一屏只有 2.2 分钟，只有它的 1/3）
* **幅度跟屏宽走，不跟像素数走。** 口径改成「一屏宽 = 多少秒」，平板、桌面宽窗口和手机上同样比例的手势幅度一致；短视频模式也不会再「手指挪一点就跑到片尾」
* **两个模式同一套规则。** 主窗口与短视频共用同一份手势层，幅度一起生效；进度条是按位置定位的控件，不受影响

## v2.6.2

### Changelog

* **Controls stay when paused.** Auto-hide used to keep its 5 s countdown running while playback was paused — you'd pause to look at a frame, look back, and the title bar and control bar were gone. Countdowns now only run while playing, and pausing (or reaching the end of a file) brings the bars back. Matches YouTube / VLC / mpv / PotPlayer / IINA
* **One rule set instead of two timers.** The countdown used to be two ad-hoc `Timer`s in `Player` plus four booleans, with twenty-odd call sites each resetting them by hand. It is now one scheduler (`controls_auto_hide.dart`) with explicit inputs: playing, hovering, seeking, overlay open, setting on/off. The "re-armed by hand" paths are gone, so the states can no longer drift apart
* **Hidden controls are really hidden.** The control bar slid out by a hard-coded `-128` px while the compact two-row layout is 140 px tall, leaving a 12 px strip of buttons on screen — clickable, and it swallowed taps meant to bring the bars back. The bars now slide out by their own height and stop taking pointer input while hidden
* **Tap responds immediately.** With `TapGestureRecognizer` + `DoubleTapGestureRecognizer` in the same arena, a single tap had to wait out the 300 ms double-tap window before it did anything (measured). Single taps now fire on pointer-up; the double-tap action is layered on top of the first tap, which is what YouTube / PotPlayer / mpv do. Short-video keeps the deferred tap (its single tap pauses playback, so an early pause would be audible)
* **Menus no longer outlive the controls.** Opening the rate menu, play queue, settings, volume popover and friends used to let the control bar slide away underneath its own popup. Whether an overlay is up is now derived from the route stack, so every entry point is covered instead of the few that remembered to hold a flag
* **Drag-seeking no longer pops the whole control bar.** Pause-to-keep was a little too eager on the first pass: a horizontal scrub temporarily pauses playback, so the bars would spring up in the middle of the gesture. Only the bottom readout shows while scrubbing now
* **A deliberately slower tap still counts.** The tap recognizer briefly ignored presses held longer than 300 ms; long-press (speed boost) only steps in at 500 ms, so that window did nothing at all. Removed
* **The mini progress readout fades on its own.** With "auto-hide controls" switched off, the thin progress readout that appears while seeking with the keyboard stayed on screen forever (its timer was gated on the same setting). It is a transient readout now: always dismissed, while the full bars keep respecting the setting

### 更新日志

* **暂停不再收起控制栏。** 以前暂停之后 5 秒计时照样走：暂停下来看清一帧，回头标题栏和控制栏已经没了。现在只在播放中倒计时；暂停、播到结尾、播放出错都会把控制栏放回来 —— 与 YouTube / VLC / mpv / PotPlayer / IINA 一致
* **一套规则代替两套计时器。** 以前是 `Player` 里两个临时 `Timer` 加四个布尔量，二十多个调用点各自手动重置。现在收敛成一个调度器（`controls_auto_hide.dart`），输入只有播放中 / 悬停 / 拖动 / 有弹层 / 设置开关，不再有「各处补一次重置」的分叉
* **收起就是真的收起。** 控制栏以前按写死的 `-128px` 滑出，而窄屏两行布局实测 140px 高 —— 屏幕底部会留一条 12px 的按钮条，能点到，还会吃掉「点击唤出控制栏」的那一次点击。现在按自身高度滑出，并在收起时不参与命中测试
* **点击立刻响应。** `TapGestureRecognizer` 与 `DoubleTapGestureRecognizer` 放在同一个竞技场里时，单击要等 300ms 双击窗口结束才生效（实测）。现在单击在抬手时立即触发，双击叠加在第一下之后 —— YouTube / PotPlayer / mpv 就是这个做法。短视频保留延迟单击（它的单击是播放/暂停，提前执行会听见一次多余停顿）
* **弹层开着时控制栏不再自己收掉。** 以前打开倍速菜单、播放队列、设置、音量面板时，控制栏会在这层弹层底下滑走。现在「有没有弹层」直接读路由栈，所有入口一次覆盖，不再依赖某个按钮记着去挂标志
* **拖动 seek 不再弹整套控制栏。** 第一版的「暂停即常驻」对拖动略显积极：横滑会临时暂停播放，控制栏会在手势中途弹出来。现在拖动中只有底部的瞬时读数
* **点得慢一点也算单击。** 单击识别器一度忽略按住超过 300ms 的点击，而长按（倍速）要 500ms 才介入 —— 中间这段等于什么都没发生。已移除该上限
* **迷你进度不再常驻。** 关掉「自动隐藏控制栏」后，键盘快进唤出的细进度条以前会一直留在屏幕上（它的计时器跟这个开关绑在一起）。现在它是瞬时读数：一定会自己消失，而完整控制栏仍然尊重设置


### Changelog

* **Seeking no longer fights the decoder.** Dragging used to fire a real seek every 120 ms, so the picture kept jumping and stuttered on slow devices and network sources. Now a drag only moves the preview — zero decoding work — and the picture catches up once your finger rests for 350 ms; releasing lands exactly and resumes. Drag, short-video swipe and both progress bars share this one rule.
* **No more flicker in the seek readout.** The centre chip was rebuilt with a per-frame key, so its contents cross-faded on every frame while dragging. It now only re-renders when the value actually changes, and the delta has a fixed width so the chip does not jitter between `+9s` and `+10s`.
* **Cleaner release.** If the picture already caught up while your finger was resting, releasing no longer seeks a second time (that was the white flash on let-go), and the preview is only dropped after the player's position has actually moved.
* **Double-tap is millisecond-accurate.** It used to go through the second-truncated `forward` / `backward` helpers, so a 5 s step could land 4.2 s away and the two modes read different player instances. Both now seek from the live position with full precision.
* **Volume / brightness keep up.** Platform writes are coalesced (serial, latest value wins) instead of one call per frame, so the level no longer lags behind your finger or floods the platform channel on fast swipes.
* **Tapping the short-video progress bar behaves like the main slider** — pause, land, resume — instead of seeking while playing.

### 更新日志

* **拖动不再和解码器抢资源。** 以前每 120ms 就发一次真实 seek，画面反复跳变，低端机和网络源上直接卡成幻灯片。现在拖动只移动预览值（零解码开销），手指**停住 350ms** 画面才跟上；松手精确落定并续播。画面横滑、短视频横滑、两条进度条共用这一套规则。
* **拖动读数不再闪。** 中央胶囊以前每帧都换 key，导致内容每帧交叉淡入淡出；现在只在数值真正变化时重建，增量也改成固定宽度，`+9s` 到 `+10s` 不会再让胶囊跳一下。
* **松手更干净。** 手指停住时画面已经跳到目标的话，松手不再重复 seek 一次（那一下白闪就是它），预览也改成等播放器位置真的移动之后再收起。
* **双击改成毫秒精度。** 以前走 `forward` / `backward` 的秒级截断，跳 5 秒实际可能只跳 4.2 秒，两个模式读的还是不同实例；现在都从实时位置按毫秒精度落点。
* **音量 / 亮度跟得上手。** 平台写入改为「串行 + 只保留最新值」，不再每帧一次调用，快速滑动时既不会落后于手指，也不会把平台通道打满。
* **短视频进度条点击**改成与主窗口滑块一致（暂停 → 落点 → 续播），不再「播放中跳一下继续播」。

## v2.6.0

### Changelog

* **Unified seek gestures.** The main player and short-video mode now share one gesture layer instead of two divergent implementations. Horizontal drag pauses playback, previews the target position live (120 ms throttled seek), lands exactly where you release and resumes if it was playing — identical in both modes.
* **One threshold everywhere.** An 8 dp dead zone plus a 1.4x dominant-axis ratio decide whether a drag is seeking, volume/brightness or page-turning. Diagonal swipes no longer get captured by the wrong gesture, and short video no longer steals a horizontal step before scrolling to the next clip.
* **Double-tap zones aligned.** Left / right third rewinds / forwards by the configured step (previously the main window used 25% and short video had no on-screen feedback), the middle third plays/pauses (desktop keeps fullscreen). Both modes now show the same centred `±Ns` chip.
* **Live position readout while scrubbing.** The control bar slider, the minimal progress overlay and the short-video footer all read the same preview value, so the time and thumb follow your finger instead of lagging behind the player callback. Scrubbing shows `target / duration  ±delta` in the centre.
* **Volume / brightness rebuilt.** Both now use base value + accumulated offset (200 px = full scale) instead of per-frame deltas, so they no longer drop the first part of the gesture or fall behind on fast swipes; brightness/volume indicators share the same centred chip as seek feedback.
* **Controls no longer disappear mid-scrub.** Auto-hide is suspended while seeking (and re-armed afterwards instead of stopping for good).

### 更新日志

* **滑动快进统一。** 主窗口与短视频模式不再各写一套手势，改为共用同一份实现：横滑即暂停、本地预览实时跟手（120ms 节流 seek）、松手精确落点并在原本播放时续播 —— 两个模式行为完全一致。
* **判定阈值统一。** 8dp 死区 + 1.4 倍主轴优势比决定这次滑动是调进度、调音量亮度还是翻页。斜滑不再被错误的功能抢走，短视频也不会先拖一下进度再翻页。
* **双击分区统一。** 左 / 右 1/3 按设置的步长快退 / 快进（主窗口此前是 25%，短视频此前没有画面提示），中间 1/3 播放暂停（桌面端仍是切全屏）。两个模式都显示同样的居中 `±Ns` 提示。
* **拖动时有实时读数。** 控制栏进度条、极简进度浮层、短视频底部时间读取同一个预览值，时间与滑块跟手而不是等播放器回调；拖动中画面中央显示「目标位置 / 总时长 ±增量」。
* **音量 / 亮度重做。** 改为「基准值 + 累计位移」（200px 满量程），不再丢起手的第一段位移，快速滑动也不会跟不上手；指示器与快进提示共用同一套居中胶囊。
* **拖动时控制栏不再中途消失。** seek 期间暂停自动隐藏，结束后重新计时（而不是就此停摆）。

## v2.5.2

### Changelog

* **Storage fixes.** WebDAV subdirectories and file names containing `#` / `?` now get the correct URL; one unreadable entry no longer fails a whole local folder, and directory stats are read in small concurrent batches; clearing the Android path field no longer crashes, and SAF folders are not blocked by the global storage permission.
* **Responsive control bar.** Controls no longer overflow on narrow phones or tablet-width windows; audio track, storage and fullscreen move into the More menu in the compact layout.
* **Seeking and window state.** Dragging the main progress bar is throttled (120 ms, exact final position on release); the maximize button follows real window events; closing the window flushes the last position / size / maximized state.
* **Persistence hardening.** Settings, queue and history now live in private JSON files (credentials stay in encrypted storage); a failed read is no longer treated as empty data and cannot overwrite the old file; writes are serialized and coalesced; startup waits for stores to load; old data is migrated from encrypted storage automatically.
* **Search, short video and gestures.** Closing search cancels the background scan; short-video page sync, long-press speed restore, scrub lifecycle and touch/mouse detection are fixed; the short-video pool no longer initializes libass.

### 更新日志

* **存储修复。** WebDAV 子目录和含 `#` / `?` 的文件名不再拼错 URL；本地目录里单个坏条目不会让整个文件夹报错，目录信息改为小批量并发读取；Android 清空路径输入不再崩溃，SAF 目录不再被全局存储权限拦住。
* **响应式控制栏。** 窄屏手机 / 平板宽度下按钮不再溢出；紧凑布局把音轨、存储、全屏收进「更多」菜单。
* **进度与窗口。** 主进度条拖动按 120ms 节流（松手补发最终位置）；最大化按钮跟随真实窗口事件；关窗前补存最后的窗口位置 / 大小 / 最大化状态。
* **持久化加固。** 设置、队列、历史迁移到应用私有 JSON 文件（凭据仍在加密存储）；读取失败不再当成空数据覆盖旧文件；写入串行并合并；启动时等待 store 加载完成；旧版数据会自动从加密存储迁移。
* **搜索、短视频与手势。** 关闭搜索会取消后台扫描；短视频程序化翻页、长按倍速恢复、进度拖动生命周期、触摸 / 鼠标判定均已修复；短视频播放器池不再初始化 libass。

## v2.5.1

### Changelog

* **The Dav defaults are prefilled, not read-only.** A new WebDAV connection still starts with `Dav` / `/dav` / `5244` / `admin` / `123456`, but every field is now editable right away — no switch to unlock. An existing connection keeps its saved values
* No other changes.

### 更新日志

* **Dav 默认值改成预填，不再只读。** 新建 WebDAV 时仍会带出 `Dav` / `/dav` / `5244` / `admin` / `123456`，但所有字段一开始就能直接修改，不需要先解锁开关；编辑已有连接仍按保存的值展示
* 本版无其他变化。

## v2.5.0

### Changelog

* **Notch / edge-to-edge top bar.** The title bar, the minimal progress title, the stats overlay and the short-video back button now sit below the status bar / display cutout (`MediaQuery.viewPadding.top`), and Android is allowed to draw into the cutout area (`LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES`). The video itself is untouched and stays centred
* **Control auto-hide is configurable.** Settings → Play now has "Auto-hide controls" (on/off) and "Hide after" (2 / 3 / 5 / 10 / 15 / 30 seconds). Defaults keep the previous behaviour (on, 5 s)
* **WebDAV: built-in Dav profile.** A new WebDAV connection starts with `Dav` / `/dav` / `5244` / `admin` / `123456` filled in and locked; turn "Default Dav profile" off to edit any of them. The host is still yours to fill (the lightning button reads the default gateway). The default password lives in the app — fine for a self-hosted / LAN device, change it for anything reachable from the internet
* No other changes.

### 更新日志

* **刘海 / 全面屏顶部适配。** 标题栏、迷你进度标题、统计 OSD 和短视频返回按钮都会让出状态栏 / 刘海安全区（`MediaQuery.viewPadding.top`）；Android 允许内容画进挖孔区域（`LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES`）。视频画面本身不动，仍然居中
* **控制栏自动隐藏可配置。** 设置 → 播放里新增“自动隐藏控制栏”开关与“隐藏延迟”（2 / 3 / 5 / 10 / 15 / 30 秒）。默认保持原来的行为（开启，5 秒）
* **WebDAV 内置 Dav 配置。** 新建 WebDAV 时默认填好 `Dav` / `/dav` / `5244` / `admin` / `123456` 并锁定；关掉“默认 Dav 配置”开关即可修改任意项。主机仍需你填（小闪电可读网关）。默认密码写在客户端里——自建 / 局域网设备没问题，公网可达的 NAS 请务必改掉
* 本版无其他变化。

## v2.3.5

### Changelog

* **The WebDAV "default gateway" button actually works now.** Android 10+ blocks apps from reading `/proc/net/route`, and `ip route` is usually blocked by SELinux as well, so on Android the button could never fill in the host. It now asks the system through `ConnectivityManager` (the same source the OS uses for the active network's default route), with `/proc/net/route` / `ip route` kept as fallbacks. The added `ACCESS_NETWORK_STATE` is a normal install-time permission: no prompt, no user action
* Windows: `route print` now gets 8 seconds (large routing tables with a VPN, Docker or several NICs could exceed the old 3-second timeout), and a PowerShell `Get-NetRoute` fallback was added
* If the gateway still cannot be read, the dialog now says "enter it manually" instead of just failing silently
* No other changes.

### 更新日志

* **WebDAV 的“读取默认网关”按钮真的能用了。** Android 10+ 禁止应用读 `/proc/net/route`，`ip route` 也基本被 SELinux 拦掉，所以之前 Android 上这个按钮必然失败。现在改为通过系统 `ConnectivityManager` 查询当前网络的默认路由（和系统自己用的是同一份数据），`/proc/net/route` / `ip route` 保留为兜底。新增的 `ACCESS_NETWORK_STATE` 是安装时普通权限，不弹窗、不需要用户操作
* Windows：`route print` 超时从 3 秒放宽到 8 秒（开了 VPN / Docker / 多网卡时路由表大，旧超时可能不够），并增加 PowerShell `Get-NetRoute` 兜底
* 如果仍然读不到，对话框会明确提示“请手动填写”，不再只是静默失败
* 本版无其他变化。

## v2.3.4

### Changelog

* **Desktop: closing the window now saves your position.** Alt+F4, the taskbar close button and the in-app close button all go through one `WM_CLOSE` handler that saves the current playback position before destroying the window. A 30-second autosave (only once playback has advanced 20 seconds) covers crashes and force-kills as well
* **A file that cannot be played now says so.** Opening has a 15-second timeout and every file switch invalidates the previous loader session — a slow network source can no longer land on top of the file you just switched to. Timeouts and decode errors show a card with the file name and a Retry button, in normal and short-video mode alike
* **Resume works reliably again.** The resume decision waits for the history to be read from disk and is made once per file; `duration` changes during opening no longer drag you back to an old position. Switching files or stopping re-arms it
* **Android: mixed local + SAF queues are saved.** A queue containing `content://` entries used to stop being persisted entirely; now only the session-only SAF entries are stripped (the current index is remapped), and the rest survives a restart. Deleting the last local item no longer brings it back on the next launch
* **"Open with" / command-line auto-play race fixed.** The app state and the play queue load independently; a launch flag is now shared, so a file opened from the command line or an Intent starts playing regardless of which store finished first
* **Drag and drop across folders.** Dropping several files builds the queue from the dropped list itself (duplicates and non-media files filtered); previously only the first file's folder was scanned, the other files were dropped silently, and a path mismatch could leave a queue that played nothing. Relative paths (`iris movie.mp4`) now work too
* **Volume fixes.** "Muted + volume 0" now unmutes and restores 80% in one click; dragging the volume slider no longer writes the whole encrypted app state on every frame (once on release), and fast mouse-wheel steps are no longer lost (coalesced 400 ms write)
* **The control bar no longer vanishes while you aim at it.** The 5-second auto-hide honours pointer hover on the title / control bars and restarts the timer when the pointer leaves
* **Seeking while dragging is throttled** (120 ms, exact final position on release) in both the main player and short-video mode, instead of sending dozens of mpv seek commands per drag
* **Queue order is consistent.** The file picker, drag and drop and the command line now use the same sort by name / size / modified time as the file browser
* **WebDAV: new "default gateway" shortcut.** A small lightning button next to the Host field fills in the router's IP (Windows `route print`, Linux / Android `ip route` / `/proc/net/route`, macOS `route -n get default`). If it cannot be read, the dialog says so instead of guessing
* Short video: the playback-stats OSD is no longer offered there (it had no data source); programmatic page jumps no longer commit intermediate pages
* No other changes.

### 更新日志

* **桌面端关窗会保存进度了。** Alt+F4、任务栏关闭和自绘标题栏的 X 现在走同一个 `WM_CLOSE` 处理：先保存当前位置，再销毁窗口。另加 30 秒自动保存（位置前进超过 20 秒才写），崩溃 / 被强杀也能兜住
* **播不了的文件会明确报错。** 打开加了 15 秒超时，切文件会作废上一轮装载 —— 慢速网络源不会再“晚到”并顶掉你刚切到的文件。超时 / 解码失败会显示文件名片 + 重试按钮，普通模式和短视频模式都有
* **续播恢复可靠了。** 恢复判断会等历史记录读盘完成，且每个文件只决策一次；打开期间 `duration` 多次变化不会再把你拽回旧位置。切文件 / 停止后会重新允许恢复
* **Android：本地 + SAF 混合队列会保存了。** 以前队列里只要有一条 `content://` 就整份不落盘；现在只剔除重启后打不开的 SAF 条目（当前索引自动映射），其余照常保留。删掉最后一条本地条目也不会在下次启动时“复活”
* **“用其他应用打开” / 命令行的自动播放竞态修复。** 设置与播放队列是两个独立异步加载的 store，现在共用一个启动标记：从命令行或 Intent 打开文件，不管哪个先加载完都会自动播
* **跨文件夹拖放。** 拖入多个文件时直接用拖入列表建队列（去重、过滤非媒体）；以前只扫第一个文件所在目录，其他文件被静默丢弃，路径对不上时还会出现“队列有内容但什么都不播”。相对路径（`iris movie.mp4`）也能用了
* **音量修复。** “静音 + 音量 0”点一次就取消静音并恢复到 80%；拖动音量滑杆不再每帧把整份加密状态写盘（松手写一次）；快速滚轮不再丢步（400ms 合并写）
* **鼠标停在控制栏上时不会被自动隐藏了。** 5 秒自动隐藏会看指针是否停在标题栏 / 控制栏上，指针离开时重新计时
* **拖动进度条时 seek 节流**（120ms，松手补最终位置），主界面和短视频模式一致，不再一次拖动发几十条 mpv seek
* **队列顺序统一。** 文件选择器、拖放和命令行现在都跟文件浏览器用同一套排序（名称 / 大小 / 修改时间）
* **WebDAV：新增“默认网关”快捷按钮。** 主机框右侧的小闪电会自动填入路由器 IP（Windows `route print`、Linux / Android `ip route` / `/proc/net/route`、macOS `route -n get default`）；读不到就在输入框下方提示，不瞎猜
* 短视频：不再提供播放统计 OSD（那边没有数据源）；程序化翻页不会再提交中间页
* 本版无其他变化。

## v2.3.3

### Changelog

* **Much smaller APK: 65.6 MB → 35.4 MB (-46%) on arm64.** Three things were carrying the weight: a 16.5 MB CJK subtitle font (21% of the package), a second playback engine (FVP: `libffmpeg` + `libmdk` + `libass`, 12.2 MB) and a duplicated copy of every dependency's licence text. All three are gone; nothing that you asked to keep was touched
* **Subtitles are removed.** The bundled Noto CJK font, the subtitle panel, sidecar `.srt/.ass` scanning, the "burn subtitles into the screenshot" option, the preferred-subtitle-language setting and the automatic selection of embedded subtitle tracks are gone, and `libass` subtitle rendering plus the Flutter subtitle layer are switched off — so a video with embedded subs no longer paints a row of tofu boxes. The `S` shortcut and the control-bar button now open audio tracks only. Startup also no longer copies 16.5 MB from assets to the app directory on first launch
* **FTP is removed; WebDAV is unchanged.** This also drops the bundled `media_stream` local HTTP server (the app no longer starts a background streaming server during launch), the patched `pure_ftp` copy, and `shelf`/`shelf_router`. Save-side migration: FTP storages are dropped from the saved storage list, and queue / history entries pointing at FTP files are filtered out on load (so the rest of the queue and history still restore instead of being discarded wholesale)
* **FVP backend removed; Media Kit (libmpv/FFmpeg) is the only player.** Short video mode never used FVP (no player pool there), and keeping it meant shipping a patched in-tree copy just to dodge a Windows start-up crash. Also removed: the "player backend" setting, the `video_player` / `wakelock_plus` dependencies and the `third_party/fvp` patch. Windows package: 44.3 MB → 35.6 MB (installer 33.1 → 26.6 MB)
* Licence page now uses Flutter's own `LicenseRegistry` (the same NOTICES that were already shipped): the 619 KB, 12k-line `oss_licenses.dart` is gone
* UI text uses the system font again (Android: Noto Sans CJK, Windows: Microsoft YaHei): `google_fonts` used to download Noto Sans SC over the network at runtime, a hidden start-up request
* Removed the unused `cupertino_icons` package and the Gradle task that downloaded the subtitle font at build time
* Unchanged: video playback and resume, short video mode (pool, preload, swipe, double-tap seek, volume button), WebDAV, play queue / shuffle / repeat, history, screenshots, rotation / flip, playback stats, search
* No other changes.

### 更新日志

* **安装包小了一半：arm64 从 65.6MB 降到 35.4MB（-46%）。** 重量来自三处：16.5MB 的中日韩字幕字体（占包体 21%）、第二套播放内核（FVP：`libffmpeg` + `libmdk` + `libass`，12.2MB）、以及一份重复打包的依赖许可文本。三处全部移除；你要保留的功能一个没动
* **移除字幕功能。** 内置 Noto CJK 字体、字幕面板、同目录 `.srt/.ass` 扫描、"截图烧入字幕"选项、首选字幕语言设置、内嵌字幕自动选中全部删除；同时关闭了 libass 字幕渲染与 Flutter 字幕层——带内嵌字幕的视频不会再盖一层方块。`S` 快捷键与控制栏按钮现在只打开音轨。首次启动也不再从 assets 复制 16.5MB 字体到应用目录
* **移除 FTP（WebDAV 保持不变）。** 顺带移除内置的 `media_stream` 本地 HTTP 服务（启动时不再起后台推流服务器）、打补丁的 `pure_ftp`、`shelf`/`shelf_router`。存档迁移：保存过的 FTP 存储会从列表丢弃；队列 / 历史里指向 FTP 文件的条目在加载时被过滤掉（其余队列和历史照常恢复，不会整份丢掉）
* **移除 FVP 后端，只保留 Media Kit（libmpv/FFmpeg）。** 短视频模式本来就没用过 FVP（那边没有预载池），留着它还得在仓库里维护一份打补丁的副本才能避开 Windows 启动崩溃。一并移除："播放器后端"设置、`video_player` / `wakelock_plus` 依赖、`third_party/fvp` 补丁。Windows 包：44.3MB → 35.6MB（安装器 33.1 → 26.6MB）
* 许可页改用 Flutter 自带的 `LicenseRegistry`（就是构建时本来就打包的 NOTICES）：删掉了 619KB、1.2 万行的 `oss_licenses.dart`
* 界面文字改回系统字体（Android：Noto Sans CJK；Windows：微软雅黑）：`google_fonts` 以前会在运行时从网络下载 Noto Sans SC，是一个隐藏的启动请求
* 移除未被引用的 `cupertino_icons`，以及 Gradle 里构建期下载字幕字体的步骤
* 保持不变：视频播放与续播、短视频模式（池 / 预载 / 滑动 / 双击快进 / 音量按钮）、WebDAV、播放队列与随机循环、历史、截图、旋转 / 翻转、播放统计、搜索
* 本版无其他变化。

## v2.3.3-rc.2

### Changelog

* **The FVP backend is gone; Media Kit is now the only player.** FVP (mdk-sdk) was an optional second backend, but short video mode never used it (no player pool there — it fell back to a stripped-down single-video path), it required a patched in-tree copy to avoid a Windows start-up crash, and it pulled in `video_player` + `wakelock_plus`. Videos that used to need "switch to FVP" can be played from the Media Kit (libmpv/FFmpeg) backend; if a rare file still fails, FVP can be brought back as an optional build later
* Removed together with it: `libffmpeg` (8.3 MB) / `libmdk` (2.3 MB) / `libass` (1.5 MB) on Android, `ffmpeg-9.dll` / `mdk.dll` / `libass.dll` (8.3 MB) on Windows, the "player backend" setting, `wp`-style per-backend branches in the video view / short video fallback / audio track list, and the `video_player` / `wakelock_plus` dependencies
* Windows also loses the in-tree `third_party/fvp` patch, so there is no longer a patched C++ dependency to maintain
* Everything you asked to keep is untouched: video playback and resume, short video mode (pool / preload / swipe / double-tap seek / volume button), WebDAV, queue, history, screenshots, rotation and stats
* Expected APK size: about 49.9 MB → 37.7 MB on arm64 (65.6 MB before v2.3.3)
* No other changes.

### 更新日志

* **移除 FVP 后端，只保留 Media Kit。** FVP（mdk-sdk）原本是可选第二后端，但短视频模式从来没用上它（没有预载池，只能回退到残缺的单条模式），还得在仓库里维护一份打补丁的副本才能避开 Windows 启动崩溃，并且额外拖着 `video_player` + `wakelock_plus` 两个依赖。以前"切到 FVP 才能播"的文件请用 Media Kit（libmpv/FFmpeg）；真遇到极少数播不了的文件，以后可以作为可选构建再加回来
* 一并移除：Android 的 `libffmpeg`（8.3MB）/ `libmdk`（2.3MB）/ `libass`（1.5MB），Windows 的 `ffmpeg-9.dll` / `mdk.dll` / `libass.dll`（8.3MB），"播放器后端"设置项，视频画面 / 短视频回退 / 音轨列表里的分支代码，以及 `video_player` / `wakelock_plus` 依赖
* Windows 侧也不再需要 `third_party/fvp` 那份 C++ 补丁，少一个需要跟上游同步的维护点
* 你要保留的部分一律未动：视频播放与续播、短视频模式（池 / 预载 / 滑动 / 双击快进 / 音量按钮）、WebDAV、播放队列、历史、截图、旋转、播放统计
* 预期包体：arm64 约 49.9MB → 37.7MB（v2.3.3 之前是 65.6MB）
* 本版无其他变化。

## v2.3.3-rc.1

### Changelog

* **The APK is a lot smaller: subtitles are gone.** IRIS used to bundle a 16.5 MB CJK font (21% of the APK) purely so libass could draw Chinese/Japanese subtitles, and copied it to the app directory on first launch. Subtitle support (embedded and sidecar) has been removed together with that font, the subtitle picker, the sidecar `.srt/.ass` scanning, the "burn subtitles into screenshot" option and the preferred-subtitle-language setting. Videos now always play without a subtitle track (no more auto-selecting an embedded track). The `S` shortcut and the control-bar button now open audio tracks only
* **FTP support has been removed** (WebDAV is unchanged). This also drops the bundled `media_stream` local HTTP server, so the app no longer starts a background streaming server at launch, plus the patched `pure_ftp` copy. A previously saved FTP storage is dropped from the saved list on first launch; local / WebDAV storages and favourites are unaffected
* Licence page now comes from Flutter's own `LicenseRegistry` (the same NOTICES that were already shipped): the 619 KB, 12k-line `oss_licenses.dart` is gone
* UI text uses the system font again: `google_fonts` used to download Noto Sans SC from the network at runtime, which was a hidden startup request; the font now follows the system (Noto Sans CJK on Android, Microsoft YaHei on Windows)
* Removed the unused `cupertino_icons` package (its font was shipped but never referenced) and the build-time font download step in Gradle
* Unchanged: video playback (Media Kit + FVP backends), short video mode, gestures, play queue, history/resume, screenshots, rotation, stats, search and WebDAV streaming
* Expected APK size: about 62.6 MiB → 48 MiB on arm64
* No other changes.

### 更新日志

* **安装包明显变小：字幕功能已移除。** 以前为了让 libass 能画中日文字幕，包里内置了一份 16.5MB 的中日韩字体（占 APK 21%），首次启动还会复制到应用目录。现在字幕支持（内嵌 + 外挂）连同这份字体一起移除：字幕选择面板、同目录 `.srt/.ass` 扫描、"截图烧入字幕"选项、首选字幕语言设置都已删除，视频一律不带字幕轨播放（不再自动选中内嵌字幕）。`S` 快捷键与控制栏按钮现在只打开音轨
* **移除 FTP 支持**（WebDAV 保持不变）。顺带移除了内置的 `media_stream` 本地 HTTP 服务——应用启动时不再起后台推流服务器，也去掉了打补丁的 `pure_ftp`。之前保存过的 FTP 存储在首次启动时会从列表里自动丢弃；本地存储、WebDAV 与收藏不受影响
* 许可页改用 Flutter 自带的 `LicenseRegistry`（就是构建时本来就打包的 NOTICES）：删掉了 619KB、1.2 万行的 `oss_licenses.dart`
* 界面文字改回系统字体：`google_fonts` 以前会在运行时从网络下载 Noto Sans SC（一个隐藏的启动请求），现在跟随系统（Android 是 Noto Sans CJK，Windows 是微软雅黑）
* 移除未被引用的 `cupertino_icons`（字体一直在包里但代码从未使用），以及 Gradle 里构建期下载字体的步骤
* 保持不变：视频播放（Media Kit + FVP 双后端）、短视频模式、手势、播放队列、历史/续播、截图、旋转、播放统计、搜索、WebDAV 播放
* 预期包体：arm64 约 62.6 MiB → 48 MiB
* 本版无其他变化。

## v2.3.2

### Changelog

* **Queue navigation no longer crashes on an empty queue**: pressing Ctrl + ← / → , the media keys, or the previous / next buttons after the queue has been emptied used to throw a `StateError` (`.first` / `.last` on an empty list) straight out of the key handler. It now does nothing
* **Auto-play after a video ends can no longer run off the end of the queue**: if the last entry was deleted while it was playing, finishing it read `playQueue[0]` on an empty list. The "what plays next" rule (single-item repeat / loop all / stop at the end) now lives in one shared helper used by both the Media Kit and the FVP backend, so the two cannot drift apart again. One behaviour fix comes with it: with "repeat all" and a single-file queue the video now really replays (it used to stay stopped on the last frame)
* **Playback progress is restored only once per file**: `duration` can change several times while a video is opening (probing, resolution changes), and each change re-ran the resume logic, dragging you back to the old position. Resuming now happens on the first known duration only; switching files / stopping re-arms it
* **Update check has a timeout and tolerates odd version tags**: the request used to hang forever on a broken network (the row stayed on "check update"), and a tag such as `v2.3.0-rc.1` threw a `FormatException`. The request now times out after 10 s, and version parsing accepts a `v` prefix, a `-rc.1` pre-release suffix and a `+25` build number. A pre-release is never reported as newer than the same release, and a release without a build for your platform is no longer an error
* **Storage permission is requested only once**: on Android 10 and older, choosing "don't ask again" made the old code call itself recursively forever (hang / stack overflow). The result is now returned to the caller so the file panel can offer the "go to settings" path
* **FTP: 10 s connection timeout, and a failure is no longer an empty folder**: an unreachable server used to leave the file panel spinning for 30 s, then show an empty directory. It now times out quickly and surfaces as "unable to fetch files"; the connection is also closed on failure instead of leaking the socket
* **Mute state is now written to disk**: `toggleMute` fired the save without awaiting it, so the state was occasionally lost
* **CI now runs `flutter analyze` and `flutter test`** before building (it used to build only), and the removed `--delete-conflicting-outputs` flag is gone from the workflow
* No startup / launch-path changes in this release: it is pure logic, permissions and networking
* No other changes.

### 更新日志

* **空队列时上一条 / 下一条不再崩溃**：队列被清空后按 Ctrl + ←/→、媒体键或控制栏的上一条 / 下一条，会在按键回调里直接抛 `StateError`（对空列表取 `.first` / `.last`）。现在什么都不做
* **视频播完自动连播不再越界**：播放中把最后一条删掉，播完时会对空列表取 `playQueue[0]`。连播规则（单条循环 / 列表循环 / 播到末尾停下）现在收进一个公共函数，Media Kit 与 FVP 两个后端共用，不会再改一边漏一边。顺带修一个行为：列表循环 + 队列只剩一条时现在会真正重播（以前会停在最后一帧）
* **播放进度每个文件只恢复一次**：打开视频期间 `duration` 会变化多次（探测、变分辨率），每次变化都会重跑恢复逻辑，把已经看到一半的你拽回旧进度。现在只在首次拿到时长时恢复；切歌 / 停止后会重新允许恢复
* **检查更新加超时，版本号容错**：网络异常时请求以前会一直挂着（界面停在「检查更新」），`v2.3.0-rc.1` 这类 tag 会抛 `FormatException`。现在请求 10 秒超时；版本解析兼容 `v` 前缀、`-rc.1` 预发布后缀与 `+25` 构建号。预发布不会被当成比同号正式版更新，发布里没有对应平台的安装包也不再算错误
* **存储权限只申请一次**：Android 10 及以下选择「不再询问」时，旧实现会无限递归调用自己（卡死 / 爆栈）。现在把结果返回给调用方，由文件面板引导去系统设置
* **FTP：连接超时 10 秒，失败不再伪装成空文件夹**：服务器不可达时以前会转圈 30 秒再显示一个空目录。现在很快超时并显示「无法获取文件」；失败时也会断开连接，不再泄漏 socket
* **静音状态会落盘**：`toggleMute` 调用 `save` 时没有 await，导致静音状态偶尔丢失
* **CI 增加 `flutter analyze` + `flutter test`**（此前只构建不测试），并清掉了工作流里已被移除的 `--delete-conflicting-outputs` 参数
* 本版**不含任何启动链路改动**：只有纯逻辑、权限与网络
* 本版无其他变化。

## v2.3.1

### Changelog

* **Rolled back every change from 2.4.0 and 2.4.1**: those releases introduced a launch regression (a black screen) on some devices. This build restores the exact v2.3.0 behaviour — none of the 2.4.x startup, permission, player-UI or networking changes are included
* Nothing else changed compared with v2.3.0. The version code is higher (25) than 2.4.1's, so this build can be installed directly over 2.4.x

### 更新日志

* **已撤回 2.4.0 / 2.4.1 的全部改动**：这两个版本在部分设备上引入了启动黑屏。本版本恢复到 v2.3.0 的完整行为，不包含任何 2.4.x 的启动、权限、播放器界面或网络改动
* 与 v2.3.0 相比没有其他变化。版本号（25）高于 2.4.1，可直接覆盖安装 2.4.x

## v2.3.0

### Changelog

* **Windows: the accessibility workaround for the engine crash (flutter/flutter#175041) is now built in and enabled by default** — Windows builds start normally out of the box, no environment variable or command-line flag needed. The trade-off is unchanged: while the workaround is active, IRIS turns its own Windows accessibility integration off, so screen readers cannot read the app. If you need accessibility tools to work (and accept the crash risk), opt out with `IRIS_ENABLE_WINDOWS_A11Y=1` or `--enable-windows-a11y`; the old `IRIS_DISABLE_WINDOWS_A11Y=1` / `--disable-windows-a11y` are still accepted. The README troubleshooting section has been updated
* **Short video mode: double-tap seek feedback** — double-tapping the right / left quarter now shows a brief "±Ns" pill in the centre of the picture (it reads the configured seek step, e.g. 5 s), so you can see how far the jump went; the long-press speed effect is unchanged
* Short video mode fixes: a queue change while a video was still loading could let stale loading work land on a reassigned slot (occasionally playing the old video briefly or hiding the loading spinner early) — that race is closed; fine-tuning the device volume with the mouse wheel no longer loses steps when several wheel events arrive at once; and the press-and-hold mute gesture now tolerates a bit of natural finger movement (8 px) instead of treating it as a volume slide
* **Player: the volume popover no longer swallows the first scroll-up while muted** — it now unmutes and raises the volume in one step (before, the first scroll unmuted but left the volume at 0, so nothing could be heard)
* Keyboard: Ctrl + C (stop) now clears auto-play exactly like the stop button; holding the volume arrow keys no longer writes to disk on every key repeat (the final value is saved when the key is released)
* Stability: the playback history is capped at 300 entries (it used to grow forever, making every progress save slower); the fullscreen toggle now honours the requested state instead of always flipping; the folder search dialog discards stale results and no longer touches a closed dialog; opening a file whose path is not in the listing no longer throws; audio cover lookup handles storage errors; and the first-frame wait no longer overrides a pause or a file switch made while the video was still opening
* Structure (no behaviour change): the short video screen, the playback control bar and the file browser were split from giant single-widget files into focused modules (wheel / scrub / volume / feed widgets; layout + button modules; file list row + bottom bar). All unit and widget tests pass
* No other changes.

### 更新日志

* **Windows：引擎崩溃（flutter/flutter#175041）的无障碍兼容规避已内置、默认生效** —— Windows 版开箱即用，不再需要任何环境变量或命令行参数。代价照旧：规避生效时 IRIS 会关闭自身的 Windows 无障碍集成，屏幕阅读器无法读取应用。如你确实需要读屏、且愿自担崩溃风险，可用 `IRIS_ENABLE_WINDOWS_A11Y=1` 或 `--enable-windows-a11y` 显式退出；旧的 `IRIS_DISABLE_WINDOWS_A11Y=1` / `--disable-windows-a11y` 仍然兼容。README 故障排查一节已同步更新
* **短视频模式：双击快进 / 快退反馈** —— 双击画面右侧 / 左侧四分之一区域时，画面中央短暂显示「±Ns」提示（取设置里的实际步长，如 5s），跳了多少一目了然；长按倍速光效保持不变
* 短视频模式修复：装载进行中队列发生变化时，过期的异步装载可能落到已被重新分配的槽位上（偶发播放到旧视频 / 加载指示提前熄灭）——该竞态已修复；鼠标滚轮微调设备音量在连续快速滚动时不再丢步；按住音量按钮的静音手势现在容忍几像素的自然抖动（滑动判定 8px），不再被误判成滑动
* **播放器：静音时音量浮层上滚不再"第一步白滚"** —— 现在一步到位：取消静音并同时加音量（此前第一格只取消静音、音量仍是 0）
* 键盘：Ctrl + C（停止）现在与控制栏停止按钮一致，会清除自动播放标记；按住音量方向键不再每个按键重复都写一次磁盘（松开时落盘最终值）
* 稳定性：播放历史上限 300 条（此前无限增长，每次保存进度越来越慢）；全屏开关改为按传入的目标值设置而不是无条件取反；文件夹搜索对话框会丢弃过期结果、关闭后不再写入状态；打开不在列表中的文件不再抛异常；音频封面查找处理存储错误；首帧等待不再覆盖用户在打开期间做出的暂停 / 切歌操作
* 结构（无行为变化）：短视频界面、播放控制栏、文件浏览面板从单个巨型组件拆分为职责单一的小模块（滚轮 / 拖动 / 音量 / 画面组件；布局 + 按钮模块；文件行 + 底部工具条）。全部单元 / 组件测试通过
* 本版无其他变化。

## v2.2.0

### Changelog

* **Long-press speed-up** now shows the same effect everywhere: a soft white light streak breathing on the left and the right edge of the picture, in the normal player and in short video mode — the box with the speed number in the middle of the screen is gone, the centre of the picture stays clean. The effect lives in one shared widget (`lib/widgets/speed_boost_effect.dart`) instead of two copies, and its animation stops while hidden
* **Short video mode volume button** (added in 2.1.0) was reworked: it sits at the top of the right-hand action column (above the play / pause button), and it now adjusts the **device volume** (the absolute volume the hardware volume keys change) instead of the player's software volume, exactly like the up / down drag in the normal player. It also reacts much faster: the long press is recognised after 0.1 s (was 0.5 s), the level is written straight to the system (no batching through the player), the current volume shows up as soon as you hold the button, and sliding is 2 px per 1 %. Tapping still only mutes IRIS itself, and the system volume panel stays hidden while adjusting
* **Fixed videos starting with sound but a black picture** ("开局黑屏"): the player now opens videos paused and waits for the first frame to be ready before playback starts, so audio and picture appear together. Short video mode also decodes the first frame of the preloaded neighbours, so swiping to the next video shows a picture right away
* **Shuffle rework**: the random order is regenerated every time shuffle is switched on (and the file order is restored when it is switched off), and the queue is re-shuffled on launch when shuffle is enabled, so every start of the app plays a fresh order — the whole list is played through in random order, with the current video kept first. Both the control-bar button and Ctrl + X use the same code path now
* Stability: waiting for the first frame is capped by a timeout so a video can never stall the player; shuffle / queue sorting handle empty, single-item and unknown-index queues safely
* No other changes.

### 更新日志

* **长按倍速动效统一**：主播放界面与短视频模式都改成画面左右两侧各一道呼吸的白色光带，画面中央的倍速提示方块去掉，中央区域保持干净。动效抽成一个公共组件（`lib/widgets/speed_boost_effect.dart`），两处共用、不再各写一套，隐藏时动画自动停掉
* **短视频模式音量按钮**（2.1.0 新增）重做：位置移到右侧操作栏最上方（暂停按钮之上）；改为调节**设备音量**（绝对音量，就是手机音量键看到的那个），与主界面上下拖动完全一致；响应也更快——长按识别 0.1s（原 0.5s）、音量直写系统（不再经播放器批量写入）、一按住就显示当前音量、滑动灵敏度 2px = 1%。点击仍然只静音 IRIS 自己，调节期间不弹系统音量条
* **修复"开局有声音但画面黑着"**：视频现在先以暂停方式打开，等首帧就绪后再开始播放，音画一起出现；短视频模式还会把预载的上一条 / 下一条先解出首帧，滑过去立刻有画面
* **随机播放机制重做**：每次打开随机都会**重新洗牌**（关闭时恢复文件原始顺序），启动应用时若随机开着也会重洗一次，因此每次打开应用都是新的顺序——按这份顺序把整个列表播完，当前这条始终排在最前。控制栏按钮与 Ctrl + X 现在走同一套逻辑
* 稳定性：等待首帧带超时兜底，个别视频不会把播放卡住；随机 / 队列排序对空队列、单条队列、下标不存在等情况都做了保护
* 本版无其他变化。

## v2.2.0-rc.2

### Changelog

* Short video mode: the volume button now adjusts the **device volume** — the absolute volume you see with the hardware volume keys — instead of the player's own software volume, so it behaves exactly like the up / down drag in the normal player. Tap still only mutes IRIS itself (other apps keep playing), and starting to slide while IRIS is muted unmutes it first so the change is audible
* Sliding now reacts much faster: the device volume is written straight to the system (no more 100 ms batching through the player), the current device volume appears as soon as the long press is recognised (no waiting for the first movement), and the sensitivity matches the normal player's drag (2 px = 1%)
* The system volume panel stays hidden while adjusting (IRIS shows its own indicator) and is restored afterwards / when leaving the mode
* Desktop: scrolling the wheel over the button fine-tunes the device volume as well
* No other changes.
* This is a release candidate (RC) build for testing before the next stable release.

### 更新日志

* 短视频模式：音量按钮改为调节**设备音量**（绝对音量，就是手机音量键看到的那个），不再改播放器自身的软件音量——手感和行为与主界面上下拖动完全一致。点击仍然只静音 IRIS 自己（不影响其他应用）；静音状态下开始滑动会先自动取消静音，否则调了也听不到
* 滑动明显更跟手：设备音量直写系统（不再经播放器 100ms 批量写入），长按一识别就显示当前设备音量（不用等第一次滑动），灵敏度也与主界面上下拖动对齐（2px = 1%）
* 调节期间不弹系统音量条（IRIS 自己已有指示器），结束调节 / 退出模式后恢复
* 桌面端：指针悬停在按钮上滚轮同样改为微调设备音量
* 本版无其他变化。
* 本版本为候选发布版（RC），用于正式版发布前的测试验证

## v2.2.0-rc.1

### Changelog

* Long-press speed-up now uses the same effect in the normal player and in short video mode: a soft white light streak breathing on the left and the right edge of the picture, instead of the box with the speed number in the middle of the screen. The effect is one shared widget (`lib/widgets/speed_boost_effect.dart`), so both screens stay in sync, and the centre of the picture is left clean. Nothing else about the gesture changed (long-press to speed up, release to go back to the normal rate)
* Short video mode: the volume button moved up to the top of the right-hand action column (above the play / pause button) — higher up in the bottom-right corner, clear of the bottom info bar. Tap is still mute / unmute, hold and slide up / down still adjusts the volume
* Short video mode: holding the volume button now takes over the gesture after 0.1 s instead of 0.5 s, so the volume starts following your finger much sooner; holding without sliding still counts as a tap (mute / unmute), and a normal tap keeps working as before
* No other changes.
* This is a release candidate (RC) build for testing before the next stable release.

### 更新日志

* 长按倍速动效：主播放界面与短视频模式改为同一套动效——画面左右两侧各一道呼吸的白色光带，取代原先画面中央的倍速提示方块；动效抽成一个公共组件（`lib/widgets/speed_boost_effect.dart`），两处共用、不再各写一套，画面中央也保持干净。手势本身没有任何变化（长按加速、松手恢复原速）
* 短视频模式：音量按钮上移到右侧操作栏最上方（暂停按钮之上），即右下角更靠上的位置，不再贴着底部信息栏。点击仍是静音 / 取消静音，按住后上下滑动仍是调音量
* 短视频模式：按住音量按钮的识别时间由 0.5s 缩短到 0.1s，音量明显更跟手；按住不滑动松手仍算点击（静音 / 取消静音），普通点击与之前一致
* 本版无其他变化。
* 本版本为候选发布版（RC），用于正式版发布前的测试验证

## v2.1.0

### Changelog

* Short video mode: new volume button in the right-hand action column (below the screenshot button)
  * Long-press it and slide up / down to adjust the volume — this only works while the button itself is held, so swiping the feed, tapping to pause, double-tap seeking, dragging to scrub and the long-press speed-up all keep working as before; a level indicator appears in the middle of the screen while adjusting
  * Tap it to mute / unmute (tapping it at 0% restores 80%); the icon follows the current level and the muted state
  * Adjusting the volume while muted automatically unmutes, and the value is written to the settings when you let go
  * Desktop: scrolling the wheel over the button fine-tunes the volume instead of switching videos
* No other changes.

### 更新日志

* 短视频模式：右侧操作栏（截图按钮下方）新增音量按钮
  * 长按按钮后上下滑动即可调节音量——仅在按住按钮时生效，滑动翻页、点击暂停、双击快进、横向拖动快进与长按倍速等原有手势完全不受影响；调节时画面中央显示音量指示
  * 点击按钮 = 静音 / 取消静音（音量为 0 时恢复到 80），图标跟随当前音量与静音状态
  * 静音状态下调节音量会自动取消静音，松手后写入设置
  * 桌面端：指针悬停在按钮上滚动滚轮可微调音量（不再翻页）
* 本版无其他变化。

## v2.0.3

### Changelog

* Short video mode: fixed the picture being displayed with a wrong aspect ratio (e.g. a square or squashed frame) which could appear after entering the mode or after switching videos, and only went away after re-entering the mode or another switch. Root cause: each video is opened in a freshly created player of the pool, and the player's video output (texture + surface size) is created asynchronously in parallel with the media open — when the media finished opening first, media_kit's surface-size sync was lost and the picture stayed at the initial 1x1 size. The pool now waits for the video output before opening a video, and additionally re-syncs the surface size once after loading and once right before a video is shown (idempotent, Android only)
* Fixed both modes playing sound at the same time when switching between the normal and short video mode quickly (e.g. tapping a video and immediately entering short video mode): the outgoing player is now explicitly silenced before the mode is switched — its disposal is asynchronous, so it could keep playing while the other mode had already started. The short video pool also opens videos paused and starts playback only after the load completes, so leaving the mode while a video is still loading can no longer produce sound
* Short video mode: subtitles are no longer rendered (the subtitle track is disabled, saving decoding/rendering work)
* Short video mode: scrubbing no longer reads a stale playback state captured at build time — pausing first and then dragging to seek could resume playback unexpectedly (or not resume at all)
* Stability: all fire-and-forget player commands (pause / stop / dispose / seek) are now guarded, so a player that is being disposed can't raise an unhandled error
* No other changes.

### 更新日志

* 短视频模式：修复画面比例异常（例如变成方形 / 被拉伸）——进入模式或切换视频后可能出现，重进模式或再切一条才恢复。根因：池内每个视频都用新建的播放器打开，而播放器的视频输出（纹理 / 画面尺寸）与视频打开是并行初始化的；视频先打开时 media_kit 的画面尺寸同步会丢失，画面一直停留在初始的 1x1 尺寸。现在池内会等视频输出就绪再打开视频，并在装载完成后、视频即将展示时各补一次尺寸同步（幂等，仅 Android）
* 修复快速切换普通模式 / 短视频模式时两个播放器同时出声（例如刚点开视频就进短视频模式）：切换前会先显式静音即将被替换的播放器——它的销毁是异步的，否则会在新模式开始播放后还在出声；短视频池也改为"先暂停打开、装载完成后再播放"，装载途中退出模式不会再出声
* 短视频模式：不再显示字幕（关闭字幕轨，省去字幕解码 / 渲染开销）
* 短视频模式：进度拖动不再读取构建时捕获的过期播放状态——先暂停再拖动快进时，松手可能会意外恢复（或不恢复）播放
* 稳定性：所有"发后不管"的播放器命令（暂停 / 停止 / 销毁 / 跳转）都做了保护，播放器正在销毁时不会再抛出未处理的错误
* 本版无其他变化。

## v2.0.2

### Changelog

* Short video mode: mouse-wheel switching is now robust on high-resolution wheels and remote-desktop sessions — small/partial wheel deltas (which these devices and tools send instead of full notches) are accumulated and switch once a threshold is reached, instead of being ignored; standard wheels behave exactly as before (one notch = one switch)
* No other changes.

### 更新日志

* 短视频模式：鼠标滚轮切换现在兼容高精度滚轮与远程桌面——这类设备/工具会把一个滚轮刻度拆成许多小增量发送，此前会被直接忽略（表现为滚轮完全无反应）；现在会累积到阈值后切换，标准滚轮行为与之前完全一致（一格 = 一次切换）
* 本版无其他变化。

## v2.0.1

### Changelog

* Workaround for a Windows crash (0xC0000005) that could happen right after launch or during the first interactions: Flutter's Windows engine has a known accessibility-bridge crash (flutter/flutter#175041, see also #192689) that is triggered when a UI Automation client — remote-desktop tools such as Chrome Remote Desktop, screen readers, automation utilities — enumerates the window while the app is still starting. This cannot be fixed from inside the app, so this release adds an opt-in compatibility switch that turns the app's Windows accessibility integration off, which avoids the crash (the same approach was verified by other affected apps; see the upstream issue).
  * Turn it on with the environment variable `IRIS_DISABLE_WINDOWS_A11Y=1` or the command-line argument `--disable-windows-a11y` (default: off).
  * Trade-off: while enabled, screen readers cannot see IRIS. It is meant for the machines that hit this crash; machines that never crash keep full accessibility. The switch will be removed once Flutter ships the engine fix (flutter/flutter#190903).
* Nothing else changed in this release.

### 更新日志

* 修复 Windows 端启动阶段 / 首次操作时的闪退（0xC0000005）：这是 Flutter Windows 引擎的已知无障碍桥崩溃（flutter/flutter#175041，另见 #192689）——当 UI 自动化客户端（远程桌面工具如 Chrome Remote Desktop、读屏软件、自动化工具等）在应用启动期间枚举窗口元素时触发。该问题无法在应用内直接修复，因此本版新增一个**可选**兼容开关：开启后关闭应用的 Windows 无障碍集成，从而规避崩溃（已有其他受影响产品验证此方案有效，详见上游 issue）。
  * 开启方式（二选一）：环境变量 `IRIS_DISABLE_WINDOWS_A11Y=1`，或命令行参数 `--disable-windows-a11y`（默认关闭）。
  * 代价：开启后屏幕阅读器无法读取本应用。该开关面向遇到此崩溃的机器；不受影响的机器保持完整无障碍支持。上游引擎修复（flutter/flutter#190903）发布后，本开关将被移除。
* 除上述兼容开关外，本版无其他变化。

## v2.0.0

### Changelog

* Fixed a Windows crash in the FVP playback backend: fvp 0.38.1 could crash while playing / tearing down videos and when closing the app; this build ships the patched FVP engine (upstream fixes #397 / #401, not yet released on pub)
* Fixed short video mode seek: swiping to fast-forward (or double-tapping) always started from the beginning of the video — seeks now start from the current playback position (all platforms)
* The 2.0 line brings the full dependency modernization: media stack (media_kit_video 2.0 / fvp / video_player 2.14), secure storage 11, file picker 13, permission handler 13, network drives (saf_util 3, win32 6), app links 7 — all dependencies are up to date
* The UI runs on Flutter's new standalone `material_ui` package (the Material library moved out of the Flutter SDK)
* Note: local playback history / settings reset once on the first launch after upgrading (secure storage format change)

### 更新日志

* 修复 Windows 端 FVP 播放后端的闪退：fvp 0.38.1 在播放/切换视频与关闭应用时可能崩溃；本版内置了已修复的 FVP 引擎（对应上游 #397 / #401，pub 尚未发版）
* 修复短视频模式快进：右滑快进（或双击快进）总是从视频开头开始 —— 现在从当前播放位置开始（全平台）
* 2.0 带来完整的依赖现代化：播放栈（media_kit_video 2.0 / fvp / video_player 2.14）、安全存储 11、文件选择 13、权限 13、网络盘（saf_util 3 / win32 6）、链接 7 等全部升级到最新
* 界面运行在 Flutter 新的独立 `material_ui` 包上（Material 库已从 SDK 拆出）
* 注意：升级后首次启动会重置一次本地播放历史 / 设置（安全存储格式变更）

## v1.8.2-rc.4

### Changelog

* Full dependency modernization: the media stack (media_kit_video 2.0 / fvp 0.38 / video_player 2.14), secure storage (flutter_secure_storage 11), file picker (file_picker 13), permissions (permission_handler 13), network drives (saf_util 3, win32 6), links (app_links 7) and all other dependencies are now up to date
* The UI migrated to Flutter's new standalone `material_ui` package (the Material library is moving out of the Flutter SDK); the look & feel is expected to stay the same — please report any visual differences you spot
* Note: because of the secure storage upgrade, local playback history / settings will reset once on the first launch after this update

### 更新日志

* 依赖全面现代化：播放栈（media_kit_video 2.0 / fvp 0.38 / video_player 2.14）、安全存储（flutter_secure_storage 11）、文件选择（file_picker 13）、权限（permission_handler 13）、网络盘（saf_util 3、win32 6）、链接（app_links 7）等全部依赖升级到最新
* 界面迁移到 Flutter 新的独立 `material_ui` 包（Material 库正从 SDK 拆出）；预期观感不变，如有样式差异请反馈
* 注意：由于安全存储组件大版本升级，本次更新后首次启动会重置一次本地播放历史 / 设置（一次性）

## v1.8.2-rc.3

### Changelog

* Short video mode on PC: the mouse wheel now switches videos wherever the pointer is in the mode — including over the bottom info bar, the progress bar area and the side buttons, which previously ignored scrolling (a code-review follow-up on rc.2)

### 更新日志

* 短视频模式 PC 端：鼠标滚轮现在在界面任意位置都能切换视频——包括此前无响应的底部信息栏、进度条区域和侧边按钮（对 rc.2 的代码复查跟进）

## v1.8.2-rc.2

### Changelog

* Short video mode: the loop / speed / volume settings are now applied before the video is opened, so the first video can no longer briefly play at the default volume right after entering the mode (a code-review follow-up on rc.1)
* The amount of player commands per switch is reduced, so the first video also starts a bit faster

### 更新日志

* 短视频模式：在打开视频前先应用循环 / 倍速 / 音量设置，修复进入模式后首个视频可能短暂以默认音量播放的问题（对 rc.1 的代码复查跟进）
* 减少每次切条的播放器命令往返，首个视频起播也更快

## v1.8.2-rc.1

### Changelog

* Fixed the rare case where the first video in short video mode could not be scrubbed (its duration could stay unknown): the progress bar now recovers automatically, and duration is re-synced with a fallback even if the player misses the event
* Seeking no longer jumps to the start while the duration is not yet known, and the first video starts playing sooner when entering the mode
* After releasing the progress bar, it no longer snaps back before the seek lands
* This is a release candidate (RC) build for testing before the next stable release

### 更新日志

* 修复短视频模式中首个视频偶发无法拖动进度条的问题（时长信息可能一直未就绪）：进度条现在会自动恢复，即使播放器漏报事件也会兜底同步时长
* 时长未知时跳转不再误跳到开头；进入模式时首个视频开始播放更快
* 松手后进度条不再先回跳再跳转（等到实际跳转生效后再收起预览）
* 本版本为候选发布版（RC），用于正式版发布前的测试验证

## v1.8.1

### Changelog

* Much smoother progress bar scrubbing in short video mode: playback pauses while you drag, the bar / thumb / time bubble follow your finger in real time, preview seeks are throttled, and playback resumes exactly where you release
* Fixed the mismatched bright band near the progress bar in landscape: the footer gradient now also covers the progress bar area, blending the darkening into the video evenly
* Added fade transitions for the loading indicator, the long-press speed hint and entering short video mode

### 更新日志

* 短视频模式进度条拖动大幅优化：拖动时自动暂停播放，进度条 / 圆点 / 时间气泡实时跟手，预览跳转做了节流，松手后精确跳转并恢复播放
* 修复横屏下进度条区域与视频亮度不一致的"亮条"问题：底部渐变现在覆盖进度条区域，暗部与视频衔接自然
* 加载指示、长按倍速提示、进入短视频模式增加淡入淡出过渡

## v1.8.0

### Changelog

* Short video mode now uses a preload player pool (previous / current / next): swiping is seamless and the adjacent videos are visible while dragging — no more loading gap between videos (Media Kit backend; FVP keeps the lightweight behavior)
* The progress bar is draggable: drag it to scrub (with a thumb and a time bubble) or tap it to jump to a position
* Long-press speed-up now shows a speed indicator overlay
* The playback progress of recycled videos is saved automatically, and the mode switches the player cleanly when entering / leaving

### 更新日志

* 短视频模式升级为预载播放器池（上一条 / 当前 / 下一条）：滑动切换无缝衔接，滑动过程中即可看到下一条画面，不再出现切条加载空白（Media Kit 后端；FVP 后端保持轻量模式）
* 进度条支持直接拖拽调进度（带拖动圆点和时间气泡），点击进度条可直接跳转
* 长按倍速播放新增速度指示浮层
* 槽位被复用的视频会自动保存播放进度；进入 / 退出短视频模式时播放器切换更干净

## v1.7.0

### Changelog

* Short video mode (Douyin style): one video per screen with vertical swipe navigation — enter it from the new button on the control bar or the ⋮ menu
* The feed plays the videos of the current play queue (audio files are skipped); each video loops, so it plays like a short-video app
* Feed gestures: swipe up / down to switch videos (mouse wheel or ↑ / ↓ keys on desktop), tap to play / pause, double-tap to seek, long-press to speed up, drag horizontally to scrub
* Leave the mode with the back button, Esc, or the Android back gesture, and return to the normal player
* Videos in short video mode always play from the beginning (no resume); works with both the Media Kit and FVP playback backends

### 更新日志

* 新增短视频模式（抖音式竖向信息流）：一屏一条视频、上下滑动切换，入口在控制栏新按钮和 ⋮ 菜单中
* 信息流播放当前播放列表里的视频（自动跳过音频），单条循环播放
* 模式内手势：上下滑动切换（桌面端可用滚轮或 ↑ / ↓ 键）、单击播放/暂停、双击快进快退、长按倍速、左右拖动调节进度
* 返回键 / Esc / Android 返回手势退出模式，回到普通播放器界面
* 短视频模式内视频始终从头播放（不续播），Media Kit / FVP 两种播放后端均可用

## v1.6.1

### Changelog

* Playback stats overlay (Ctrl + I) now shows and hides instantly
* Double-tap fast-forward / rewind now follows the configurable skip duration
* Screenshots now respect rotation / flip, and save more reliably on Android (falls back to the app folder without the "all files access" permission)
* Shortcuts panel corrections: F opens storages; the panel can be opened with Shift + ?
* Screenshot image encoding moved off the UI thread to reduce jank

### 更新日志

* 播放统计浮层（Ctrl + I）现在即开即用，立即显示/隐藏
* 双击快进/快退遵循"快进/快退时长"设置
* 截图会跟随画面旋转/镜像；Android 上保存更稳（无"所有文件访问"权限时自动回退到应用目录）
* 修正快捷键面板（存储为 F；面板本身可用 Shift + ? 打开）
* 截图编码移到后台线程，减少卡顿

## v1.6.0

### Changelog

* Screenshot: capture the current frame (Ctrl + S) and save it to your pictures folder
* Rotate / flip the video: rotate 90°/180°/270°, or mirror horizontally / vertically (Ctrl + T)
* Playback stats overlay: resolution, frame rate, dropped frames, decoder, bitrate (Ctrl + I)
* Configurable skip duration for keyboard and gesture seeking, with a separate step for Shift
* History popup: clear all history, and a proper empty state
* Keyboard shortcuts reference panel (? on desktop)
* Pure black (OLED) theme option that saves power on OLED screens
* Refreshed dependencies for better performance and stability
* Reduced runtime overhead: verbose player logging is now disabled in release builds

### 更新日志

* 截图：一键截取当前画面（Ctrl + S）并保存到图片目录
* 画面旋转/翻转：90°/180°/270° 旋转，以及水平/垂直镜像（Ctrl + T）
* 播放统计浮层：分辨率、帧率、丢帧、解码器、码率（Ctrl + I）
* 快进/快退时长可自定义，按住 Shift 使用另一档步长
* 播放历史支持一键清空，并新增空状态提示
* 新增快捷键参考面板（桌面端按 `?`）
* 新增纯黑（OLED）主题，OLED 屏幕更省电
* 升级依赖，提升性能与稳定性
* 降低运行开销：release 版本默认关闭播放器详细日志

## v1.5.3

### Changelog

* Long-press the screen to speed up playback, and the long-press speed can be configured in settings
* Manually and smoothly zoom the video (pinch to zoom, Ctrl + scroll wheel, or the zoom button)
* Search videos and audio in the current folder
* Remember window size and position (can be disabled in settings)

### 更新日志

* 长按屏幕加速播放，长按倍速可在设置中调整
* 可手动无极调节画面缩放（双指捏合、Ctrl + 滚轮、或缩放按钮）
* 支持在当前文件夹搜索视频和音频
* 记住窗口大小和位置（可在设置中关闭）

## v1.5.2

### Changelog

* Migrate to MPL-2.0 license
* Add more media type support
* Fix key open subtitle and audio track issue
* Fix popup layer cannot be closed with `Esc` key issue

### 更新日志

* 迁移到 MPL-2.0 许可证
* 添加更多媒体类型支持
* 修复按键打开字幕和音频轨道的问题
* 修复弹出层无法使用 `Esc` 键关闭的问题

## v1.5.1

### Changelog

* Adjusted the playback control bar style in compact layout
* Clicking “Check update” in the Microsoft Store version redirects to the Store page
* Fixed forward and backward issues

### 更新日志

* 调整了紧凑布局下的播放控制栏样式
* 微软商店版本中点击检查更新将跳转至商店页面
* 修复了快退快进的问题

## v1.5.0

### Changelog

* Updated app icon
* Added a stop and an exit button
* Added a playback-speed selector that activates with a touch-and-hold gesture
* Fixed URI handling
* Improved stability and performance

### 更新日志

* 更换应用图标
* 添加停止按钮和退出按钮
* 添加触控长按激活的播放速度选择器
* 修复 uri 处理
* 优化了稳定性和性能

## v1.4.2

### Changelog

* Fix audio cover issue
* Improve uri handling

### 更新日志

* 修复音频封面问题
* 改进 uri 处理

## v1.4.1

### Changelog

* Dynamic FTP streaming url

### 更新日志

* FTP 串流使用动态 url

## v1.4.0

### Changelog

* Supports FTP storage
* Supports adding local folders to the storage list
* Storage list support remote disk and network shortcuts on Windows
* Add Windows installer

### 更新日志

* 支持 FTP 存储
* 支持添加本地文件夹到存储列表
* Windows 版本存储列表支持远程磁盘和网络快捷方式
* 添加 Windows 版本安装器

## v1.3.4

### Changelog

* The Android version allows you to set the screen orientation.
* Add playback speed button.
* Add hotkeys: Step forward `+`, Step backward `-`.

### 更新日志

* 安卓版本可以设置屏幕方向。
* 添加播放速度按钮。
* 添加快捷键：帧进 `+`，帧退 `-`。

## v1.3.3

### Changelog

* Fix issue of not being able to continue playback after startup

### 更新日志

* 修复启动后无法继续播放的问题

## v1.3.2

### Changelog

* Support for custom https ports when adding WebDAV storage

### 更新日志

* 添加 WebDAV 存储时支持自定义 https 端口

## v1.3.1

### Changelog

* The data save location for the Windows version has been changed to `C:\Users\<user>\AppData\Roaming\nini22P\iris`
* Updated upstream dependencies and fixed the issue with switching subtitles in the FVP player backend

### 更新日志

* Windows 版本数据保存位置已修改为 `C:\Users\<user>\AppData\Roaming\nini22P\iris`
* 更新上游依赖，修复 FVP 播放器后端切换字幕的问题

## v1.3.0

### Changelog

* Add [FVP](https://github.com/wang-bin/fvp) player backend (Experimental, with unknown bugs)
* Adding volume adjust
* Add file sort
* Add hotkeys: Volume up ( `Arrow Up` ), Volume down ( `Arrow Down` ), Volume mute ( `Ctrl + M` ), Toggle always on top ( `F10` ), Close currently media file ( `Ctrl + C` ), Exit application ( `Alt + X` )
* Improved some visual effects

### 更新日志

* 添加 [FVP](https://github.com/wang-bin/fvp) 播放器后端（实验性，有未知bug）
* 添加音量调整
* 添加文件排序
* 添加快捷键：提升音量（ `Arrow Up` ）、降低音量（ `Arrow Down` ）、静音（`Ctrl + M`）、切换窗口置顶（ `F10` ）、关闭当前媒体文件（ `Ctrl + C` ）、退出应用（ `Alt + X` ）
* 改进了部分视觉效果

## v1.2.1

### Changelog

* Split APKs by architecture to reduce installation size.

### 更新日志

* 拆分不同架构的 APK 以减小安装包大小

## v1.2.0

### Changelog

* Support jumping to video playback from external clicks (Windows version can play by command line or dragging files to the window)
* Support adjusting brightness and volume gestures (Brightness gestures are not available on Windows version)
* Support playing online links
* Add an option to always start playback from the beginning
* On Android 11 and above, file reading is changed to using the "Manage All Files" permission
* Improved WebDAV connection test function
* Improved some visual effects

### 更新日志

* 支持从外部点击视频跳转播放（Windows 版本可以通过命令行或者拖拽文件到窗口播放）
* 支持调整亮度和音量手势（Windows 版本调整亮度手势不可用）
* 支持播放在线链接
* 添加总是从头开始播放的选项
* Android 11 以上读取文件时改为使用 `管理所有文件` 权限
* 改进 WebDAV 测试连接功能
* 改进了部分视觉效果

## v1.1.1

### Changelog

* Restore old update method for windows version (Double-click the `iris-updater.bat` in the same directory as the executable file to upgrade if you have problems updating.)

### 更新日志

* windows 版本恢复为旧的更新方式（更新出问题的可双击打开可执行文件同级目录下的 `iris-updater.bat` 升级）

## v1.1.0

### Breaking Changes

* All configurations will be cleared. Please reconfigure

### Changlog

* Display all local storage
* Support playback history
* Support random playback
* Support loop playback
* Support video zoom

### 重大变更

* 所有配置将被清空，请重新配置

### 更新日志

* 显示所有本地存储
* 支持播放历史
* 支持随机播放
* 支持循环播放
* 支持视频缩放

## v1.0.3

### Changelog

* Improve Windows version installation updates
* Fixes an issue where subtitles may not be found

### 更新日志

* 改进 Windows 版本安装更新
* 修复可能无法找到字幕的问题

## v1.0.2

### Changelog

* Support for switching built-in audio tracks
* Reduce package size for Windows version

### 更新日志

* 支持切换内置音轨
* 减小 Windows 版本包体大小

## v1.0.1

### Changelog

* Windows version support auto update

### 更新日志

* Windows 版本支持自动更新

## v1.0.0

### Changelog

* Supports WebDAV and local storage video playback

### 更新日志

* 支持 WebDAV 和本地存储视频播放
