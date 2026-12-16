# Android 运行时审计与技术债清单

> 2026-12-14 注：安卓代码已从 `src/SMAPI/Mobile/` 迁到 `src/SMAPI/Android/`，类名与文件名为迁移后的新名字。

更新：2026-12-05（基线 4.5.2）
本文件记录 `src/SMAPI/Android/*` 中尚未修完 / 尚未在真机验证的事项，可逐条推进，勾选前必须真机测过。

## 当前基线

已完成：

- 合并上游 4.5.2 并构建通过（0 error）
- 修启动崩溃：`ColorfulConsoleWriter` 在 Android 上强制 `MonitorColorScheme.None`
- 修 `Program.Main` 吞异常导致错误被掩盖
- 把安卓代码拆成 `Constants.Android.cs`、`Monitor.Android.cs`、`SCore.Android.cs`、`ModContentManager.Android.cs`
- 构建与部署解耦，新增 `scripts/push-smapi.ps1`
- 音频 cue 加载优化：OGG 解码移出主线程，单 cue attach 降到 ~0.02–0.45ms；v2 把非流式音乐改为流式、`RtapSpring` 移出主线程，彩云岭 38 个 cue 合计 ~659ms（Delighting 58.66ms → 0.04ms），详见 `android-audio-cue-loading.md`
- 真机实测：进标题页、读档、3 个 mod + 中文内容包，0 error

尚未测试：

- 大型 mod（SVE / Ridgeside 目前用 `.` 前缀关掉）、多个 C# mod、多人联机、分屏
- GMCM 配置界面、`PatchMode.Mask`、输入 `Press()`、资产传播的新一轮验证
- 长时间游玩：睡觉 / 存档 / 出货 / 节日
- Android 13 以外的机型与 OEM

## 构建与测试

```bash
dotnet build src/SMAPI/SMAPI.csproj -c Android -p:Platform=ARM64
./scripts/push-smapi.ps1 -StopApp
```

日志位置：`/storage/emulated/0/Android/data/abc.smapi.gameloader/files/ErrorLogs/SMAPI-latest.txt`

## P0 — 真 bug / 有丢档风险 / 耗电

- [x] **`MobileConsoleTool.cs` 忙等 + 锁用法错误**（2026-12-05 已修）
  - 改为 `Channel<string>` 有界(1) + DropOldest：`WriteLine` 用 `TryWrite`，`ReadLine` 用 `ReadAsync`，不再占 CPU
  - 修前：console 线程 60 秒耗 59.57 CPU 秒（约 99.3% 一核，跑在 2.46GHz 的 CPU7）
  - 修后：无线程接近 100%，整进程 60 秒 42.94 CPU 秒（约 71.6% 一核）
  - 拔 USB 实测 A/B（同房间、各 7 分钟）：
    - 旧代码（忙等）：422 秒耗 93.24 mAh ≈ **796 mAh/h**（~3.3 W），温度 33.0 → 34.5 ℃
    - 新代码（Channel）：421 秒耗 60.04 mAh ≈ **514 mAh/h**（~2.1 W），温度 34.5 → 32.2 ℃
    - 差 **~282 mAh/h（约 35%）≈ 1.17 W ≈ 每小时 7.4% 电量**，且温度不再上升
  - 电量计按 1–2 分钟批量刷新、拔线时还有校准跳变，数值误差约 ±20%

- [x] **`MobileInputTool.cs` 丢掉了 `setDown`**（2026-12-14 迁到 `Android/Input/VirtualInputBridge.cs` 时已修）
  - 原来 `OverrideButton(sButton, setDown)` 永远传 `true`
  - 修法：透传真实 `setDown`，并判 `Game1.input as SInputState` 是否为 null
  - 验证：虚拟键盘按下/抬起不再卡住

- [x] **紧急存档被关闭**（2026-12-05，有意为之）
  - `AndroidPatcher.Disable_checkForAndLoadEmergencySave` 关掉 `TitleMenu.checkForAndLoadEmergencySave`
  - `DisableSaveBackup.Prefix_emergencyBackup` 关掉 `Game1.emergencyBackup`
  - 原因：紧急存档的 UI 有 bug，且与改存档的 mod（存档编辑器等）同时使用会损坏存档
  - 处理：保持关闭；只有在先修好 UI/存档问题后才考虑恢复
  - 已接受的风险：存档过程中崩溃则没有紧急存档

- [ ] **`DisableSaveBackup.cs` 与 SpaceCore / FTM 的耦合不明确**
  - `Init()` 只注册 SpaceCore 与 FarmTypeManager 的 `OnModLoaded`
  - 反射字段 `_label`、`paddingY`、`options` 没有 null 保护；UI 文案是硬编码的
  - 修法：明确"安卓上无条件关备份"还是"跟随设置"；补 null 保护与 `TryPatch`
  - 验证：没装 SpaceCore / FTM 时行为应与装了相同

- [ ] **`AndroidLogger.cs` 日志刷屏**
  - `SaveGame.LogVerbose` 的 Harmony prefix 把每条消息都 `Console.WriteLine`
  - 修法：删掉，或用 `#if DEBUG` 包住，或改走按 adb 开关门控的 `AndroidLogger.Log`
  - 验证：正常游玩时 logcat 里没有大量 `Prefix_SaveGame_LogVerbose`

## P1 — 可靠性 / 线程安全

- [ ] **`AndroidGameLoopManager.cs`**
  - `foreach (callback)` 没有 try/catch，任一 hook 抛异常就会打断 update loop / 白屏
  - `Postfix_DoUpdate` 每帧反射取 `_accumulatedElapsedTime`，且 `SGameRunner.instance` 可能为 null
  - 修法：逐 callback try/catch、缓存 `FieldInfo`、补 null 保护；把魔法值 `0.15s` 提为常量
  - 验证：注入一个会抛异常的 callback，游戏不能死

- [ ] **`AndroidSModHooks.cs`**
  - `Register/Unregister` 里的 `Queue<>` 没锁（注释写"仅主线程"，但没有强制）
  - `StartTaskBackground` 是 fire-and-forget；存在 `#if false` 调试块
  - `queueTaskNeedToStartOnMainThread` 已是 `ConcurrentQueue`，因此 `AddTaskRunOnMainThread` 可从后台调用（音频 cue 加载就依赖这点）
  - `Register/Unregister` 仍必须只在主线程调用
  - 修法：改 `ConcurrentQueue` 或加锁；删死代码
  - 验证：游戏运行中注册/反注册

- [ ] **`AndroidModFixManager.cs`**
  - `AppDomain.AssemblyLoad` + 静态 `Action<Assembly> OnModLoaded` 没有反注册
  - `Init()` 可被重复调用 → handler 叠加
  - 多个 dictionary 非线程安全；`monitor` 在构造时捕获
  - 修法：`Instance is not null` 守卫、改用 lock / ConcurrentDictionary、封装事件
  - 验证：重复 Init 不能重复打补丁

- [ ] **`GenericConfigMenuModFix.cs`**
  - `asm.GetType(...)`、`AccessTools.Method(...)`、`Get(...)` 均无 null 检查
  - 每个 mod 加载都会订阅 `SCore.OnRenderedStepEvent`（会重复订阅）
  - 每帧都在走反射调用
  - 修法：null 保护 + `TryPatch`、加 guard flag 或反订阅
  - 验证：反复开关 GMCM 不崩溃

- [ ] **`AndroidContentLoaderManager.cs`**
  - 每次 get/set 都反射查字段（`FinishedFirst*`）→ 缓存 `FieldInfo`
  - `SGame.LoadContentEnumerator` 可能为 null，需守卫
  - `AfterLoadContent.Invoke` 没有 try/catch
  - `LoadState` / `FinishedCustomLoadContent` 是 public 可变静态字段，无锁
  - 验证：反复读档 + 切换语言

- [ ] **`AndroidSaveLoaderManager.cs`**
  - 魔法步骤值 `20/36/50` 与游戏内部实现绑死（游戏一更新就会错位）
  - `monitor` 强转 `Monitor` 后可能 NRE
  - 修法：加守卫、把常量集中并注明来源；能换稳定 API 就换
  - 验证：游戏版本变化后读新档

- [ ] **`SaveBackupZip.cs`**
  - 首次压缩失败（留下 fallback 目录）后，下一轮会打出 "Already backed up today" 并且不重试
  - `Task.Run(...).ContinueWith(...)` 没有观察异常
  - 修法：区分"备份真的成功"的标记位、记录 fault
  - 验证：制造压缩失败（如权限问题）后重开

- [ ] **`AndroidMainThread.cs`**
  - 已在主线程时 `task.Wait()` 没有快路径
  - 异常被包成 `AggregateException`，改变了行为（例如 `AssetDataForImage.PatchImage`）
  - `Init` 之前 `MainThread` 为 null
  - 修法：`if (IsOnMainThread) { callback(); return; }` + 解包异常 + null 守卫
  - 验证：主线程与后台线程各调用一次

- [ ] **`SMAPIActivityTool.ExitGame()`**
  - 先记日志再 `throw;`，可能变成崩溃而不是退出
  - 修法：调 `Finish()` 后不再抛，或把错误收尾吃掉
  - 验证：点退出游戏 / 调 ExitGame

## P2 — 代码质量 / 合并

- [ ] 删掉 6 处 `#if false`（`AndroidSModHooks` ×2、`MobileFarmChooserPatcher`、`MapMethodToStaticMethodRewriter`、`AndroidGameLoopManager`、`SpriteBatcherOptimizer`）
- [ ] 删注释掉的死代码与不用的调试 `Console.WriteLine`
- [ ] 清不用的 using（`Android.Telecom`、`Iced.Intel`、`Java.Util`、静态导入等）
- [ ] `Mods/*Fix.cs`：统一 `TryPatch` helper，类型/方法缺失时打 warning 而不是 throw，减少游戏更新后的静默崩坏
- [ ] `AssetDataForImage.PatchImage` 在官方文件里有安卓分支——考虑改成 hook / partial，减少冲突
- [ ] 把魔法数字/字符串提成常量（`0.15s`、loader steps、`K_fontScale`、UI 文案）
- [ ] `VersionInfoMenu.Init()` 缺重复订阅保护（目前只由 `AndroidPatcher.Setup` 调一次）
- [ ] `MobileFarmChooserPatcher.cs`（最大的文件）与 `Optimize/SpriteBatcherOptimizer.cs`（unsafe 指针）尚未细审

## 合并友好规则（适用所有改动）

- 新安卓代码 → `partial *.Android.cs` 或 `src/SMAPI/Android/`
- 必须改官方文件 → `#if SMAPI_FOR_ANDROID` + `// Android:` 注释 + 短 diff
- 不在官方文件里 reformat / 挪 using
- 提交前：`git diff <官方tag> -- <file>`，以及 `git merge-tree --write-tree --name-only HEAD <tag>`
- 避免 C# 14 的 `field` 关键字（SDK 9 不支持）

## 下一轮测试想法

- 打开大型 mod（SVE、Ridgeside）读档并进村
- 装 GMCM 后打开 SMAPI 的配置菜单
- 虚拟键盘 + `helper.Input.Press()` 组合
- 资产传播：农舍/配偶房间地图、切换语言、农夫贴图
- 游戏内过完整一天：睡觉、存档、出货、开关菜单
- 标题页空闲时测 CPU / 耗电（尤其 `MobileConsoleTool` 修完后）
- 换其他 Android 版本 / 其他厂商机型
