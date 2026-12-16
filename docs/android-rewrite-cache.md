# Android — 模组重写缓存

更新：2026-12-14（基线 4.5.2）
相关文件：

- `src/SMAPI/Android/ModLoading/RewrittenAssemblyCache.cs`
- `src/SMAPI/Android/ModLoading/RewrittenAssemblyCacheEntry.cs`
- `src/SMAPI/Android/ModLoading/AssemblyLoader.Android.cs`
- `src/SMAPI/Android/Commands/RewriteCacheCommand.cs`

本文说明这个缓存做什么、存在哪、什么情况下失效、出问题怎么关和清。改 `AssemblyLoader.cs` 或 `Android/ModLoading/` 之前先读这篇。

## 一句话

原来每次开游戏都要把所有 mod DLL 重新重写一遍（Cecil `RecursiveRewriter` 走完全部指令再序列化到 `MemoryStream`），结果用完就丢——ContentPatcher 单个约 1.3 秒，大整合包加起来好几秒。

现在按程序集把重写结果缓存到磁盘：

- **首次（miss）**：正常重写，然后把重写后的 DLL/PDB 加一份 sidecar JSON 写进缓存
- **之后（hit）**：直接读缓存的字节，完全跳过重写器，并把当初的 warning 与日志重放一遍（所以日志看起来和现场重写一样）
- 用 Cecil 解析这一步还在（要走依赖和 assembly resolver），但最贵的重写/序列化被省掉了

第二次启动的日志示例：

```
[SMAPI] Loading mods...
      Loaded ContentPatcher.dll from rewrite cache (saved ~1.3s).
      Rewrote ContentPatcher.dll to fix Game1.get_locations method...
...
[SMAPI] Rewrite cache: 42/58 assemblies loaded from cache (saved ~12.4s), 0 written to cache.
```

> 那句 `Rewrote ... to fix ...` 是从缓存重放出来的，不代表这次真的重写了。

## 存在哪

```
/storage/emulated/0/Android/data/abc.smapi.gameloader/files/.smapi/
  settings.json                                  { Adb, RewriteCache: { Enabled, MaxSizeBytes }, DisabledMods }
  rewrite-cache/
    v1/<AndroidBuildInfo.BuildCode>/
      ContentPatcher.<sha256-key>.dll            重写后的 DLL
      ContentPatcher.<sha256-key>.pdb            对应的 portable PDB
      ContentPatcher.<sha256-key>.json           sidecar 元数据
```

- 开关与上限在 `.smapi/settings.json` 的 `RewriteCache.Enabled` / `RewriteCache.MaxSizeBytes`（见 `android-settings.md`）；旧版 `rewrite-cache/settings.json` 会在首次启动时自动导入并删除
- `<AndroidBuildInfo.BuildCode>` 是当前 SMAPI 构建的 Unix 时间戳（由 `SMAPI.csproj` 的 `GenerateAndroidBuildInfo` 目标生成）——**换个构建就是整批新缓存**，旧构建目录会在开始加载 mod 时删掉
- `settings.json` 在构建目录之外，所以换构建不会丢配置
- 写入是原子的：先写 `*.tmp` 再 `File.Move(overwrite)`；sidecar JSON 最后写，这样中途崩溃不会留下"条目看着能用但 DLL 不完整"

## 缓存键（决定何时失效）

对下列内容做 SHA-256：

| 组成 | 为什么要算 |
|---|---|
| `FormatVersion`（1） | 布局一变就要丢掉旧的 |
| `AndroidBuildInfo.BuildCode` | 每次 SMAPI 构建（包括我们改重写器） |
| `Constants.ApiVersionForAndroid` | 4.5.2.x |
| `Constants.GameVersion` + `Constants.GetBuildVersionLabel()` | 游戏打补丁后重写语义可能变 |
| `StardewValley.dll`（长度 + mtime） | 防止游戏 DLL 变了但版本号没动 |
| Platform / GameFramework | `Android` / `MonoGame` |
| `RewriteMods` / `ParanoidWarnings` / `LogTechnicalDetailsForBrokenMods` | 会改变处理集合与日志文案 |
| 原始 DLL 的 SHA-256 | mod 更新后只让这一个 miss |
| `.pdb`（长度 + mtime） | 写进缓存的符号必须和 DLL 匹配 |
| 目录戳：同目录下所有 `*.dll` 的 `name|length|mtime` | 重写可能从相邻程序集解析类型（比如随包依赖） |

以上合起来，按程序集名在每个 loader 周期只算一次。

## `AssemblyLoader` 里的流程

所有挂钩都在 `AssemblyLoader.Android.cs` 与 `AssemblyLoader.cs` 的 `#if SMAPI_FOR_ANDROID` 里（每处约 1–5 行），方便合并上游。

1. `GetReferencedLocalAssemblies` 读到 DLL 字节后调 `TryUseRewriteCache`：
   - hit + `changed` → 用缓存里的字节/PDB 作为 Cecil 输入（下游看到的定义与现场重写后一致，例如已去掉 XNA 引用）
   - hit + 未变 → 继续解析原始文件（无 payload）
   - miss → 解析原始文件并开始计时/记消息
2. `RewriteAssembly` 入口调 `Cache.TryReplay`：
   - hit → `mod.SetWarning(...)` + 通过 `Monitor.LogOnce` 重放消息，直接返回缓存里的 `changed`，不进入重写器
   - miss → 开一个 session（收集 `ProcessInstructionHandleResult` 里记的消息）
3. 加载阶段：
   - hit + `changed` → `Assembly.Load(cachedDll, cachedPdb)`
   - miss + `changed` → 序列化后 `SaveRewritten` + `Assembly.Load(bytes, pdb)`
   - 未变 → `SaveUnchanged`（sidecar 标记不需重写）+ `UnsafeLoadFrom`
4. `Dispose` → `Flush()`：按大小裁剪并输出汇总

### 安全性

- 缓存 DLL 损坏/截断（大小不符、不是 `MZ` 开头）→ 删条目，现场重写
- 从缓存 `Assembly.Load` 抛异常 → 删条目，改用从缓存解析出的（已重写）定义重新序列化——mod 不会挂
- 缓存读写出错 → 关掉缓存并只警告一次，不让 mod 加载失败
- `ModFixRegistry`（重写后的安卓补丁阶段）每次都照常跑；目前没有注册 `RegisterAssemblyRewriter` 的 fix，所以不影响缓存

## 命令

游戏内控制台与 ADB 桥（`scripts/smapi-adb.ps1`）都可用：

```
rewrite_cache status      # 开关状态、条目数、占用、最近一轮摘要
rewrite_cache clear       # 清空缓存（下次重新生成）
rewrite_cache off         # 永久关闭（下次启动生效）
rewrite_cache on          # 重新开启
```

临时调试可用环境变量 `SMAPI_NO_REWRITE_CACHE=1`。

上限在 `.smapi/settings.json` 的 `RewriteCache.MaxSizeBytes`（默认 512 MiB），超了按 sidecar 的 mtime 删最旧的，直到降到上限的 80%。

## 改代码时注意

- 改重写器 / handler / `ModFixRegistry` **不需要**手动清缓存，因为 `BuildCode` 每次都变（缓存目录也是新的）
- **不要**把 `BuildCode` 从键里去掉，也不要让缓存跨构建复用——否则旧代码的重写结果会盖到新 mod 上
- 若给 `RewriteAssembly` 增加了新的判定输入（配置、新常量），必须同步加进 `GetCacheKey`，否则改配置后缓存会 stale
- 永远不要覆盖 `Mods/` 里的原始 DLL——缓存始终是独立副本
