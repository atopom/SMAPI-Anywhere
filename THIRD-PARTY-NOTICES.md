# 第三方组件声明

本仓库是 [Pathoschild/SMAPI](https://github.com/Pathoschild/SMAPI) 的跨平台移植分支（基线 4.5.2，LGPL-3.0，见 `LICENSE.txt`）。
本文件列出发行物中包含的第三方组件、版本、许可与来源，供合规审查与再分发核对。

**原则**：本项目不自行编译、不手工放置来源不明的二进制。所有第三方程序集要么来自上游仓库原样提交的文件（校验和一致），要么来自带版本锁定的 NuGet 包（`src/Directory.Packages.props` 集中管理）。

## 一、随仓库提交的二进制

| 文件 | 版本 | 许可 | 来源与校验 |
| --- | --- | --- | --- |
| `build/0Harmony.dll` | 2.2.2.0（241,152 字节） | MIT（© Andreas Pardeike） | 取自上游 `Pathoschild/SMAPI` 仓库 `build/0Harmony.dll`，与官方文件逐字节一致，`shasum -a 1` = `cfd3836e05a9bba99fce446370936faac9fd9a61` |
| `build/0Harmony.xml` | 同上 | MIT | 同源，随 DLL 一起提交 |

说明：上游同样以二进制形式提交 `build/0Harmony.dll` 并在 csproj 中以 `<Reference ... Private="True">` 引用，本项目沿用该做法。之所以不使用 `Lib.Harmony` NuGet 包：该包的主程序集是 merged 版本（内嵌 MonoMod），而 SMAPI 需要自行控制 MonoMod 版本。

## 二、NuGet 依赖（版本锁定于 `src/Directory.Packages.props`）

| 包 | 版本 | 许可 | 作者 |
| --- | --- | --- | --- |
| MonoMod.Common | 22.3.5.1 | MIT | 0x0ade |
| Mono.Cecil | 0.11.6 | MIT | Jb Evain |
| Newtonsoft.Json | 13.0.4 | MIT | James Newton-King |
| DeepCloner | 0.10.4 | MIT | force |
| NVorbis | 0.10.5 | MIT | Andrew Ward |
| Pathoschild.Http.FluentClient | 4.4.2 | MIT | Pathoschild |
| Pintail | 2.9.1 | MIT | Michał Dolaś |
| Platonymous.TMXTile | 1.5.9 | MIT（包内 `licenseUrl` 指向其 GitHub LICENSE） | Platonymous |
| SkiaSharp | 2.88.9 | MIT | Microsoft |
| StbImageWriteSharp | 1.16.7 | MIT（包未声明 license 字段，依上游仓库） | StbImageWriteSharpTeam |
| System.Reflection.Emit | 4.7.0 | MIT | Microsoft |
| TextCopy | 6.2.1 | MIT | CopyText contributors |
| HtmlAgilityPack | 1.12.4 | MIT | ZZZ Projects 等 |
| Markdig | 0.44.0 | BSD-2-Clause | Alexandre Mutel |

上表版本与许可均从本机 NuGet 缓存中各包的 `.nuspec` 与随包 `LICENSE` 文件读取核对，未凭记忆填写。

## 三、游戏程序集（不随本仓库分发）

`StardewValley.dll`、`StardewValley.GameData.dll`、`MonoGame.Framework.dll`、`xTile.dll`、`BmFont.dll`、`Lidgren.Network.dll` 来自用户自有的《星露谷物语》游戏安装，仅作为编译期引用，不包含在本仓库任何提交中，也不随本项目发行物分发。使用者需自行拥有合法游戏副本。

## 四、上游继承

`src/` 下绝大部分代码、`LICENSE.txt`、`.github/` 中的协作模板均继承自上游 SMAPI 仓库（LGPL-3.0）。本项目对其所做的修改同样以 LGPL-3.0 发布。
