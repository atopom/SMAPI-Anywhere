> **2026-12-14 注**：文中类名是重构前的旧名，对照关系：`CustomAudioCueModificationManager` → `AndroidAudioCueManager`，`SoundEffectVorbis` → `VorbisSoundEffect`，`AndroidSModHooks` → `AsyncTaskDispatcher`。

# Android — 音频 cue 加载（启动优化）

更新：2026-12-05（基线 4.5.2）
相关文件：`src/SMAPI/Android/Audio/AndroidAudioCueManager.cs`、`src/SMAPI/Android/Audio/VorbisSoundEffect.cs`、`src/SMAPI/Android/Threading/AsyncTaskDispatcher.cs`

本文记录**启动时 cue 修改为什么慢**以及**怎么改的**。动 `Android/Audio/` 之前先读，避免又把解码挪回主线程。

## 一句话

原来 `Data/AudioChanges` 里的每一条（SVE 约 37 个 cue）都在主线程整段解码 OGG，逐条处理，单条造成 4–74ms 卡顿（ForbiddenMaze 52.97ms），启动时主线程累计被占 0.8 秒以上。

现在拆成两阶段：

1. **在线程池解码**（并发上限 2）：读文件 + Vorbis → PCM
2. **在主线程挂载**：PCM 上传到 OpenAL + `SetSound` + `AddCue`

实测单 cue 挂载降到 **~0.02–0.45ms**（第一条 2.47ms 是 JIT），37/37 全部成功，无报错，正常进标题页。

| cue | 改前 | 改后 |
|---|---|---|
| ForbiddenMaze | 52.97ms | 0.02ms（仅挂载） |
| ForbiddenMaze_Ambient | 50.68ms | 0.45ms |
| 其他 cue | 4–74ms | 0.01–0.08ms |

### v2 — Ridgeside Village（38 首 `StreamedVorbis: false` 的音乐）

Ridgeside 把 38 首都设成 `StreamedVorbis: false`，于是仍要整首解成 PCM，并**在主线程**创建原生 `RtapSpring`（`Marshal.AllocHGlobal` + 拷贝 PCM + `rtap_spring_init`），单 cue 约 10–60ms，原生内存合计约 300–350MB。

现在 `Category: Music` 的 `.ogg` 自动走流式（和 SVE 一样），并把 `SoundEffect` / `RtapSpring` 的创建也移到后台：

| cue | 改前 | 改后 |
|---|---|---|
| Delighting（RSV，1.45MB ogg） | 58.66ms | 0.04ms |
| 其他 RSV cue | 约 10–60ms（上传） | 0.02–0.09ms |
| 38 个 cue 合计 | 数秒 + 持续卡顿 | 659ms（后台读 header） |

## 现象

启动时日志里常见这种行：

```
[21:46:52 TRACE SMAPI] Done taskOnMainThread: 'Apply CueModify key: ...ForbiddenMaze...' in 52.9731ms
```

`Done taskOnMainThread` 来自 `AndroidSModHooks.OnGameUpdating_TaskUpdate()`，它每帧在主线程跑任务，预算约 32ms/帧。单个 cue 就 50ms+，必然超预算，于是加载期间连续掉帧。

## 旧流程

`CustomAudioCueModificationManager.ApplyAllCueModifications()`

```
foreach key in Data/AudioChanges:
    AndroidSModHooks.AddTaskRunOnMainThread(() => ApplyCueModification(key))
```

`ApplyCueModification(key)` → `SoundEffectVorbis.CreateFromFilePath(path)`，全部在主线程：

1. 打开 `FileStream` 读 OGG
2. 分配 `float[]`，长度 = `总采样数 × 声道`（**整首**）
3. 分配同样长度的 `short[]`
4. 分配长度为 2 倍的 `byte[]`
5. `VorbisReader.ReadSamples()` 解整首
6. float → short → byte（`OggStream.CastBuffer` + `BlockCopy`）
7. `PlatformInitializePcm()` 把 PCM 传给 OpenAL
8. `CueDefinition.SetSound()` + `SoundBank.AddCue()`

### 为什么 50ms+

开销随曲长线性增长，因为：

- 三块和整首 PCM 同尺寸的数组（还要零初始化）
- 整首 Vorbis 解码（CPU）
- 全部样本的拷贝与格式转换
- 整块 PCM 上传到 OpenAL

像 ForbiddenMaze 这种长曲，比短音效重好几倍；同时申请三块大数组还会在启动时造成 GC / 内存尖峰。

## 新流程

```
ApplyAllCueModifications()
  └─ 每个 key 排一个主线程任务: PrepareCue(key)
        ├─ 查 cue / category / 解析路径            (主线程，极廉价)
        ├─ Task.Run → DecodeSlotAsync(slot) × N    (线程池，gate = 2)
        │     ├─ .ogg + StreamedVorbis → 只读 header (OggStreamSoundEffect)
        │     ├─ .ogg                  → DecodeFile() 解成 PCM（纯托管）
        │     └─ .wav/其他             → 什么都不做（留给主线程）
        └─ 该 key 的所有文件解码完成后
              └─ 排主线程任务: AttachCue(ctx)
                    ├─ SoundEffectVorbis.FromDecoded()  (OpenAL 上传)
                    ├─ SetSound() + OnModified + AddCue()
                    └─ cueLoadedDict.TryAdd()
```

### 线程安全规则（重要）

| 工作 | 跑在哪 | 理由 |
|---|---|---|
| 读文件 + `VorbisReader` 解码 | 线程池 | 纯托管 + 文件 I/O，不碰音频硬件 |
| `OggStreamSoundEffect.CreateOggStreamFromFileName` | 线程池 | 只读 OGG header，不建缓冲 |
| `SoundEffectVorbis.FromDecoded()`（`PlatformInitializePcm` → `RtapSpring`） | 线程池（v2 起） | 只分配/拷贝本实例的原生缓冲，不碰 audio engine / OpenAL（已用反编译确认） |
| `CueDefinition.SetSound` / `OnModified` / `SoundBank.AddCue` | **只能主线程** | 操作 sound bank 与 audio engine 状态 |
| `SoundEffect.FromFile`（.wav） | **只能主线程** | 经 audio engine 真正创建 SoundEffect |

> `FromDecoded()` 从 v2 起才能放后台，是因为 `PlatformInitializePcm` 只做 `RtapSpring`（malloc + 拷贝 + 指针初始化）。如果新版本游戏让它碰 audio engine / OpenAL，必须立刻挪回主线程。

### 实现细节

- **分块解码**：`SoundEffectVorbis.DecodeFile()` 每次读 8,192 个样本写入小缓冲再追加到 `MemoryStream`，不再同时申请三块整曲大小的数组
- **文件 I/O**：`FileStream` 缓冲 64KB + `FileOptions.SequentialScan`
- **并发**：`decodeGate`（`SemaphoreSlim(2)`）限制 PCM 解码并发，避免内存飙升；`streamGate`（`SemaphoreSlim(6)`）给更轻的 header 读取用
- **音乐自动流式**：`Category == "Music"` 的 `.ogg` 即使 mod 设了 `StreamedVorbis: false` 也走流式（可用 `ForceStreamNonStreamedMusicOnAndroid` 关掉）——v2 起
- **完成计数**：用 `settledKeys` + `settledCueCount` 统计成功与失败，跟 `totalCueCount` 比较；齐了才 `StopLoggerToScreen()` 并置 `loadStage = Loaded`（旧代码用 `cueLoadedDict.Count == cueModificationData.Count`，遇到坏文件会永久卡住）
- **单文件错误**：存进 `CueFileSlot.Error`，在主线程 attach 时打日志（不在后台线程调 `Game1.log`）
- **兜底**：同步版 `ApplyCueModification(string)` 保留，供启动之外的其他调用方使用

## 实测结果

Android 13 / arm64 真机，推 DLL → 启动游戏 → 读 `SMAPI-latest.txt`：

- `Prepare CueModify`：37 条（约 0.015–0.02ms/条）
- `Apply CueModify`：37 条（首次最高 2.47ms，其余 < 0.5ms）
- 日志无 `ERROR`、`Exception`、`Error loading sound`、`Warn!!`
- 前台为 `SMAPIActivity`，正常进标题页

## v2 — Ridgeside / 非流式音乐（2026-12-05）

### 为什么 SVE 快、Ridgeside 慢

- **SVE** 37 个 cue 全是 `StreamedVorbis: true` → 走 `OggStreamSoundEffect`，加载时只读 header（v1 移到后台后非常快）
- **Ridgeside** 38 个 cue 全是 `StreamedVorbis: false` → 必须整首解 PCM 再经 `PlatformInitializePcm` 建 `SoundEffect`

在安卓游戏里（反编译的 `Microsoft.Xna.Framework.Audio/SoundEffect.cs` + `RTAudioProcessing/RtapSpring.cs`），`PlatformInitializePcm` 做的是：

```csharp
Spring = new RtapSpring(buffer, rtapFormat, sampleRate, blockAlignment);
// RtapSpring: Marshal.AllocHGlobal(data.Length) + Marshal.Copy + rtap_spring_init
```

也就是整首 PCM 的原生拷贝 + 混响 spring 初始化，原来跑在主线程的 `AttachCue` 里，这就是单 cue 58ms 的来源（Delighting 1.45MB ogg 解出数 MB PCM）。

### v2 改了什么

1. **只对 `Category: "Music"` 自动流式**
   - `AndroidAudioCueManager` 里的常量 `ForceStreamNonStreamedMusicOnAndroid`
   - `Category == "Music"`（不区分大小写）的 `.ogg` 即使 mod 设了 `StreamedVorbis: false` 也走流式 → RSV 只读 header，不解码、不占那 ~350MB
   - 常量置 `false` 即可恢复按 mod 的 flag 走
2. **header 读取单独限流**
   - `streamGate` = 6（header 读取轻），`decodeGate` = 2（PCM 解码重、吃内存）
3. **`SoundEffect`（RtapSpring）创建移到后台**
   - `SoundEffectVorbis.FromDecoded()` 在 `DecodeSlotAsync` 里紧跟 `DecodeFile()` 调用
   - 安全的原因：`PlatformInitializePcm` 不碰 OpenAL / audio engine，只分配并拷贝本实例的原生缓冲；主线程只剩 `SetSound` + `AddCue`
4. **重复别名 Id**
   - `ApplyAllCueModifications` 里建 `Id → 最后一个 key` 的映射，非末位的 key 直接 `Settle` 跳过 → 结果确定（last-wins），也不会重复解码/上传
5. **Generation token**
   - 每次开始加载 `loadGeneration` 自增；旧 generation 的 `DecodeSlotAsync` / `AttachCue` / `Settle` 全部忽略——防止 `Data/AudioChanges` 在解码期间重载导致叠加
6. **屏幕上 logger 的重入保护**
   - 新加载取代旧加载时不再重复 `StartLoggerToScreen()`（旧代码计数不配平，overlay 可能卡在游戏里）

### 实测结果

Ridgeside Village 开启、SVE 用 `.` 前缀关掉，共 38 个 cue：

- `Cue audio ready`：38/38 全是 `via stream`（没有 `via pcm`）
- `Audio cue loading finished: 38 cues in 659.1ms`（header 读取在后台）
- `Apply CueModify` 最高 17.29ms（第一个 cue，JIT/首次 SetSound），之后 2.81ms、1.02ms，其余 < 0.1ms；对比 Delighting 原来 58.66ms
- `Prepare`/`Apply`/`Ready` 各 38 条，无 `ERROR`/`Exception`/`Error loading`/`Warn!!`
- 正常进标题页；native heap 约 166MB（此前 38 首 PCM 全挂在 RtapSpring 上）
- 日志出现两次 `Starting load cueModificationData...`（切换语言触发重载）——generation token 把旧一批结果丢弃，没有重复挂载

> 备注：RSV 音乐是否正常播放/循环还需耳朵确认（流式路径与 SVE 相同，SVE 已在线使用）；建议再跑一轮 SVE + RSV 同时开启。

## 调优与排错

- **想更快（音乐/流式）**：把 `streamGate` 从 6 往上调——注意同时打开的文件句柄别太多
- **想更快（非流式 PCM）**：把 `decodeGate` 从 2 调到 3–4，解码更快但加载期内存更高（一首长曲几十 MB）
- **音频异常/静音**：检查是不是有人把 `PlatformInitializePcm` / `AddCue` / `SoundEffect.FromFile` 挪出了主线程
- **出现 `Warn!! current task MainThread ... very long time`**：是别的任务慢，不是解码了（看日志里的任务名）
- **加载 overlay 卡住**：检查每个 key 的 `Settle()` 是否都被调到（`PrepareCue` 的提前 return 与 `AttachCue` 的 `finally` 都要覆盖）
- **`Can't apply audio cue modification ...: sound bank isn't ready`**：调用时 `Game1.soundBank` 还没准备好——正常不会出现，因为 prepare 都排在启动之后

## 提交前检查清单

- [ ] `Android` 构建（定义 `SMAPI_FOR_ANDROID`）0 errors
- [ ] 推 DLL 后真机跑：`Prepare` / `Apply CueModify` 条数与条目数一致
- [ ] 日志无新错误，能进标题页
- [ ] 开启 SVE（cue 多）做压力验证
- [ ] `git merge-tree --write-tree --name-only HEAD <官方tag>` 无冲突（文件都在 `src/SMAPI/Android/`，官方没有该目录；旧名 `Mobile/` 已改 `Android/`）

## 后续想法（未做）

- **按文件路径缓存**：存在同一个文件被多个 cue 引用的情况（如 `SDV_Fireplace.ogg`、`CastleVillageOutpostAmbience.ogg`），目前会重复解码；若要共享对象，需先理清 `SoundEffect.AddDependency()` 的语义
- **`.wav` 也提前备成 PCM**，让挂载阶段只剩上传
- **分帧上传**：性能极差的机器上可以按 `AndroidSModHooks` 的帧预算把上传拆到多帧
