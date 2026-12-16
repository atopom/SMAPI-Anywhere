# AGENTS.md — SMAPI-Anywhere

本文件是给 AI agent / 新接手维护者的操作手册：怎么构建、怎么部署到真机、怎么看日志、怎么保持与官方可合并。

`SMAPI-Anywhere` 是 [Pathoschild/SMAPI](https://github.com/Pathoschild/SMAPI) 的衍生分支，把 SMAPI 跑到官方不覆盖的平台（当前主力是 Android）。基线：官方 SMAPI **4.5.2**。

## 不可动摇的约定

- 目标框架：**`net9.0-android35.0`，仅 ARM64**。不要改 TFM、不要加 32 位。
- 必须用 **`-c Android`** 构建（该配置会定义 `SMAPI_FOR_ANDROID`）；裸 `Debug` / `Release` 走的是桌面构建，产物用不上。
- `Android` 构建内部用 `-p:BuildType=Release|Debug` 区分落点（默认 `Debug`）。两者编译出的代码相同，只是 `AndroidBuildInfo.BuildType` 不同，打包器据此决定 zip 名（`Release` 对外，`Debug` 自测）。
- 不要动 `src/MonoMod/` 与启动器侧的 `SharedLibs`，那些是钉住的二进制。
- 不要用 VS 调试器 / 热重载 / `dotnet watch` 跑这个工程。
- **所有改动必须 merge-friendly**：下一轮 `git merge <官方 tag>` 要尽量无冲突。
- 脚本优先 PowerShell（`.ps1`，必要时加 `.cmd` 包装）。文档与命令示例统一用 `.ps1` / `.cmd`。

## 必须知道的目录

| 内容 | 位置 |
|---|---|
| SMAPI 运行时 | `src/SMAPI/` |
| Toolkit | `src/SMAPI.Toolkit/` |
| 内部共享层 | `src/SMAPI.Internal/` |
| MonoMod 程序集 | `src/MonoMod/`（按二进制钉住） |
| 安卓专属代码 | `src/SMAPI/Android/` ＋ `*.Android.cs` 分部类 |
| 打包器（生成 zip） | `src/PackSMAPIZip/` |
| 解决方案 | `src/SMAPI-Android.slnx` |
| 构建产物 | `src/SMAPI/bin/Arm64/Android/` |
| 游戏程序集 | 由 `-p:GamePath=` 指定（见下） |

## 构建

`Directory.Build.props` 默认把 `GamePath` 指向 `..\Assemblies-1.6.15.3`，并把 `CopyToGameFolder` 设为 `false`（防止构建产物被复制回游戏程序集目录）。程序集目录不在默认位置时，用 `-p:GamePath=` 覆盖。

### 只编译（最快，验证代码能否过）

```bash
dotnet build src/SMAPI/SMAPI.csproj -t:Compile -c Android -p:Platform=ARM64 --nologo \
  -p:GamePath=/path/to/game-assemblies \
  -p:AndroidSdkDirectory=/path/to/android-sdk \
  -p:JavaSdkDirectory=/path/to/jdk-17/Contents/Home
```

通过标准：`0 Error(s)`。`-t:Compile` 不碰设备，日常改代码用它。

### 完整构建（产出可推送的 DLL）

```bash
dotnet build src/SMAPI/SMAPI.csproj -c Android -p:Platform=ARM64 -p:BuildType=Debug --nologo \
  -p:GamePath=/path/to/game-assemblies \
  -p:AndroidSdkDirectory=/path/to/android-sdk \
  -p:JavaSdkDirectory=/path/to/jdk-17/Contents/Home
```

产物：`src/SMAPI/bin/Arm64/Android/StardewModdingAPI.dll`。命令行构建**不会**自动部署，部署是单独一步。

### 打 zip

```bash
./pack-release.ps1     # Android + BuildType=Release，出对外包
./pack-debug.ps1       # Android + BuildType=Debug，出自测包
```

两者都调用 `scripts/pack-smapi.ps1 -BuildType <Release|Debug>`，输出到仓库根的 `Artifacts/`（已 gitignore），命名沿用启动器可识别的 `SMAPI-Android-<version>-(<buildCode>)-Release.zip`（改名需同步改启动器的解析逻辑，暂不动）。

安卓侧版本号来自 `src/SMAPI/Constants.Android.cs` 的 `RawApiVersionForAndroid`（`RawApiVersion` + `AndroidPatchNumber`）——只修安卓 bug 时手改 `AndroidPatchNumber`。

## 部署与真机测试

标准顺序：

1. 构建出 DLL
2. `./scripts/push-smapi.ps1 -StopApp` 推到设备并停掉游戏
3. 启动游戏，走标题页 / 读档
4. 读日志：`/storage/emulated/0/Android/data/abc.smapi.gameloader/files/ErrorLogs/SMAPI-latest.txt`
5. 日志干净后再判"这轮改动可用"

ADB 桥接命令（`scripts/smapi-adb.ps1`）：

```
rewrite_cache status | clear | on | off
mods list | disable <id|folder> | enable <id|folder>
```

## Merge 规则（最重要的一节）

保留这套规则的意义是：官方每次发版，我们都能用一次 `git merge` 跟上，而不是手工重放补丁。

1. 新代码一律放 `src/SMAPI/Android/`，或写成 `partial` 的 `*.Android.cs`——不改官方原文件。
2. 确实必须改官方文件时，用 `#if SMAPI_FOR_ANDROID` 包住，加一行 `// Android:` 注释，diff 控制在 10 行内；超过 10 行就该抽到安卓侧。
3. 不要在官方文件里重排 using、不要 reformat。
4. 提交前跑 `git merge-tree --write-tree --name-only HEAD <官方tag>`，有新增冲突就改代码结构，而不是硬顶补丁。
5. 避免用 C# 14 的 `field` 关键字（SDK 9 编译不过）。

## 禁忌

- 不删设备上的用户数据（`pm clear`、删 `Mods/`、删 `Saves/`）除非明确要求。
- 未经指示不 commit / push。
- 测试用游戏必须是 Play 商店版本（启动器会校验）。
- 不要把 `smapi-internal/config.json`（官方配置）和 `.smapi/settings.json`（安卓配置）混用，两者职责不同。
