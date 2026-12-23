# Android 层架构说明

本文件描述 `SMAPI-Anywhere` 的安卓实现思路与代码分布，供后续维护与移植扩展参考。

## 设计约束

官方 SMAPI 假定运行在桌面 .NET 上：有窗口、有真实键盘、游戏程序集直接可加载、主线程模型宽松。安卓上这些前提全部不成立，所以安卓层围绕三条原则设计：

1. **不动官方原文件**。所有改动通过 `partial class` 扩展点落地，官方 `.cs` 保持零修改，便于后续 merge 官方提交。
2. **运行时改写而非源码分叉**。游戏程序集（`Stardew Valley.dll` 等）是编译好的二进制，用 Mono.Cecil 在启动时改写，避免维护一份反编译源码。
3. **失败可降级**。任何一层（重写、音频、输入）不可用时尽量让游戏能起来，而不是整机崩溃。

## 代码分布

```
src/SMAPI/
├── *.Android.cs              分部类：Constants / SCore / Monitor / ModContentManager / AssemblyLoader
└── Android/                  68 个 .cs，约 6.7k 行
    ├── Bootstrap/            入口：GameActivity 接管、生命周期、启动顺序
    ├── Loading/              程序集加载与依赖解析（替代桌面 AppDomain 行为）
    ├── Rewriters/            Mono.Cecil 重写器（下详）
    ├── Facades/              门面层：把桌面 API 适配到安卓等价实现
    ├── ModFixes/             按 Mod ID / 版本打补丁的兼容修复
    ├── Audio/                音频后端（SoundEffect / 流式播放）
    ├── Input/                触摸与软键盘映射为游戏输入
    ├── Threading/            主线程调度与同步上下文
    ├── Platform/             路径、权限、应用数据目录
    ├── Configuration/        settings.json 与 Mod 配置读写
    ├── Backup/               存档备份
    ├── Adb/                  调试通道（adb 端口连通性检查）
    ├── Commands/             控制台命令的安卓适配
    ├── UI/                   标题页版本浮层等
    ├── Docs/                 内嵌文档
    ├── ModLoading/           Mod 清单扫描与加载顺序
    └── Logging/              日志落盘位置与轮转
```

## 运行时重写器

安卓上必须改写的类型集中在"桌面专有 API"上，一共八类：

| 重写器 | 改写目标 | 原因 |
|---|---|---|
| `GameWindowRewriter` | `Microsoft.Xna.Framework.GameWindow` | 安卓无窗口概念，尺寸与全屏状态需伪造 |
| `KeyboardInputRewriter` | 键盘/鼠标输入读取 | 映射到触摸与软键盘 |
| `MethodToStaticRewriter` | 实例方法调用点 | 安卓侧无实例上下文，静态化后再转发 |
| `DeepCloneRewriter` | 深拷贝辅助 | 桌面依赖的反射路径在 IL2CPP/AOT 下不可用 |
| `FarmChooserRewriter` | 存档农场选择界面 | 触屏布局与桌面不一致 |
| `LetterViewerMenuRewriter` | 信件界面 | 同上 |
| `MenuWithInventoryRewriter` | 背包类菜单 | 同上 |
| `SpriteBatchProfilerRewriter` | SpriteBatch 调用 | 去掉桌面调试钩子，降低开销 |

改写结果有磁盘缓存（见 `android-rewrite-cache.md`），游戏程序集未变时二次启动不再重跑，冷启动时间显著下降。

## Mod 兼容修复

`Android/ModFixes/` 按 Mod 维度放置补丁，目前覆盖 GMCM（含修复版）、SpaceCore、FashionSense、FarmTypeManager、SVE、QuickSave、SaveBackup。修复的基本形态是：在 Mod 加载后注入一层 shim，或替换其内部对桌面 API 的调用。

`ModFixes` 是长期维护成本最高的部分，新增 Mod 兼容按以下步骤做：

1. 在真机日志里定位报错类型/方法；
2. 判断是 API 缺失、UI 布局、还是文件路径问题；
3. 写最小补丁，优先用反射替换而不是改 Mod 源码；
4. 记进 `android-mobile-audit.md` 的兼容清单。

## 构建

```bash
export DOTNET_ROOT=/path/to/dotnet9
$DOTNET_ROOT/dotnet build src/SMAPI/SMAPI.csproj -c Android \
  -p:GamePath=/path/to/1.6.15-assemblies \
  -p:AndroidSdkDirectory=/path/to/android-sdk \
  -p:JavaSdkDirectory=/path/to/jdk-17/Contents/Home
```

产物为 `src/SMAPI/bin/ARM64/Android/StardewModdingAPI.dll`，与启动器一起打进 zip。

## 已知限制

- 仅 arm64-v8a；32 位设备跑不起来。
- 游戏版本与程序集需严格对齐（`GamePath` 指向 1.6.15.x 程序集），版本不符时重写器会在运行时找不到符号。
- 启动器版本与 SMAPI 内部常量耦合，启动器升级需同步核对 `Constants`。
- iOS 未涉及；桌面三平台不做，交回官方。
