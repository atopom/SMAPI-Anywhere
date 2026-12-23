# SMAPI-Anywhere

<p>
  <b>把星露谷物语的 Mod 框架带到官方 SMAPI 没有覆盖的平台上。</b><br>
  <sub>Taking the Stardew Valley modding framework to platforms the official SMAPI doesn't cover.</sub>
</p>

[![Base](https://img.shields.io/badge/base-SMAPI%204.5.2-e3a244?style=flat-square)](https://github.com/Pathoschild/SMAPI)
[![License](https://img.shields.io/badge/license-LGPL--3.0-blue?style=flat-square)](LICENSE.txt)
[![Android](https://img.shields.io/badge/Android-net9.0--android35.0%20arm64-3ddc84?style=flat-square&logo=android&logoColor=white)](#平台与支持度)
[![iOS](https://img.shields.io/badge/iOS-research-lightgrey?style=flat-square&logo=apple&logoColor=white)](#平台与支持度)

---

## 这是什么

官方的 [SMAPI](https://github.com/Pathoschild/SMAPI)（Stardew Modding API）只支持 **Windows / macOS / Linux** 桌面版游戏，移动端从来没有官方方案。

这个仓库是官方 SMAPI 的**衍生分支**，目标是把同一套 Mod API 和能力延伸到官方不覆盖的平台。桌面三平台仍然归官方管，这里不重复造。

## 平台与支持度

| 平台 | 状态 | 说明 |
|---|---|---|
| **Android** | ✅ 可用（arm64） | 自研安卓层：分部类 + Mono.Cecil 运行时改写 + Mod 兼容修复，配套启动器另仓库维护 |
| **iOS / iPadOS** | 🔬 研究阶段 | 卡在游戏程序集签名与沙盒限制，尚无可用方案，不承诺时间 |
| Windows / macOS / Linux | ➖ 不参与 | 官方 SMAPI 已完整支持，请直接用官方版 |

Android 端已实测的落点：游戏 1.6.15.x + 启动器 2.3.x，SMAPI API 面 4.5.2，`net9.0-android35.0`，仅 arm64-v8a（32 位设备不支持）。

## 来源与授权

本项目是**衍生作品**，遵守上游许可：

- 来源：官方 [`Pathoschild/SMAPI`](https://github.com/Pathoschild/SMAPI)，基线提交 `821167e5`（2026-03-14），已追平上游 `develop` 至 `e5b8bf3d`，API 面 4.5.2
- 安卓层：本项目自研，构思与设计见 [docs/android-architecture.md](docs/android-architecture.md)
- 许可：**LGPL-3.0**（继承官方），见 [LICENSE.txt](LICENSE.txt)。**分发本项目的二进制（zip/dll）时必须同时提供对应源码**

## 从源码构建

需要 .NET 9 SDK + `android` 工作负载、Android SDK（platform 35）、JDK 17，以及游戏 1.6.15.x 的程序集目录（`GamePath`）。

```bash
export DOTNET_ROOT=/path/to/dotnet9
$DOTNET_ROOT/dotnet build src/SMAPI/SMAPI.csproj -c Android \
  -p:GamePath=/path/to/1.6.15-assemblies \
  -p:AndroidSdkDirectory=/path/to/android-sdk \
  -p:JavaSdkDirectory=/path/to/jdk-17/Contents/Home
```

产物：`src/SMAPI/bin/ARM64/Android/StardewModdingAPI.dll`。

注意：
- `-c Android` 不能省，默认的 `Debug` / `Release` 是桌面构建
- 不传 `AndroidSdkDirectory` 会报 `XA5300: The Android SDK directory could not be found`
- 构建机与游戏程序集版本要对得上，否则重写器会在运行时找不到符号

### 第三方依赖

依赖姿态与官方 SMAPI 保持一致，不引入来源不明的二进制：

- Harmony 用仓库内 `build/0Harmony.dll`（2.2.2，与上游同源文件校验和一致），不走 `Lib.Harmony` NuGet（该包是内嵌 MonoMod 的 merged 版，会与 SMAPI 自管的 MonoMod 版本冲突）
- MonoMod 用 `MonoMod.Common` NuGet 包，版本锁定在 `src/Directory.Packages.props`
- 全部第三方组件的版本、许可与来源见 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)

部署到设备时，`0Harmony.dll` 与 `MonoMod.Common.dll` 必须进 `smapi-internal`（见 `build/deploy-local-smapi.targets`），只替换 `StardewModdingAPI.dll` 会因版本不匹配启动失败。

## 技术结构

| 位置 | 作用 |
|---|---|
| `src/SMAPI/Android/` | 安卓专属层：Bootstrap、加载协调、IL 重写、门面、Mod 修复、音频、输入、线程、平台、配置 |
| `src/SMAPI/*.Android.cs` | 分部类，在不动官方原文件的前提下提供安卓实现，便于日后合并官方更新 |
| `src/SMAPI/Android/Rewriters/` | 启动时用 Mono.Cecil 改写游戏程序集（窗口、键盘、实例方法等） |
| `src/SMAPI/Android/ModFixes/` | 热门 Mod 在安卓上的已知兼容问题，按 Mod ID / 版本打补丁 |
| `docs/android-*.md` | 安卓工程说明（重写缓存、settings.json、音频、审计清单） |

## 路线图

1. 追平官方 SMAPI 的新提交，保持 API 面同步
2. 去掉对游戏版本、启动器版本的硬编码假设，降低"游戏一升级就崩"
3. Mod 兼容清单与自动化回归（以中文环境下的 GMCM / CJB / UI Info Suite 为重点）
4. 把 `Android/` 层抽成独立项目，官方目录保持零改动
5. iOS 可行性调研（签名路径、越狱设备复现）

## 支持这个项目

- 觉得有用就点个 **Star**，或转给玩安卓版星露谷的朋友
- 遇到问题欢迎提 **Issue**，附上 `SMAPI-latest.txt` 里对应的报错段

## 鸣谢

- [Pathoschild](https://github.com/Pathoschild) —— SMAPI 本体
- SMAPI 与星露谷 Mod 社区
