# Android — SMAPI 配置（`.smapi/settings.json`）

更新：2026-12-14（基线 4.5.2）
相关文件：

- `src/SMAPI/Android/Configuration/AndroidSettings.cs`
- `src/SMAPI/Android/ModLoading/DisabledModFilter.cs`
- `src/SMAPI/Android/Commands/ModsCommand.cs`
- `src/SMAPI/Android/Loading/…`（读 `Adb` 的地方）

这份文件只存安卓专属设置，与官方的 `smapi-internal/config.json` 分开，目的是让合并官方新版本更容易。首次启动游戏会自动按默认值生成。

## 路径

```
/storage/emulated/0/Android/data/abc.smapi.gameloader/files/.smapi/settings.json
```

默认内容：

```json
{
  "Adb": true,
  "RewriteCache": {
    "Enabled": true,
    "MaxSizeBytes": 536870912
  },
  "DisabledMods": []
}
```

游戏关闭状态下可手改；涉及 mod 加载 / 启动项的值在下次开游戏时生效。

## 字段

| 字段 | 默认 | 含义 |
|---|---|---|
| `Adb` | `true` | 打开 ADB 集成：logcat 镜像（`SMAPI-Tag`）+ 控制台命令桥（`adb-commands.txt`） |
| `RewriteCache.Enabled` | `true` | 缓存已重写的 mod 程序集（见 `android-rewrite-cache.md`） |
| `RewriteCache.MaxSizeBytes` | `536870912`（512 MiB） | 缓存上限；超出后删最旧条目直到降到 80% |
| `DisabledMods` | `[]` | 加载时跳过的 mod 列表 |

`MaxSizeBytes` ≤ 0 表示使用默认值。

## 禁用 mod

`DisabledMods` 里的值匹配时**不区分大小写**，支持三种写法：

1. `manifest.json` 里的 **UniqueID**，例如 `Pathoschild.ContentPatcher`
2. mod 的**文件夹名**，例如 `ContentPatcher`
3. 相对 `Mods` 目录的**路径**，例如 `Group/ContentPatcher`

示例：

```json
{
  "DisabledMods": [
    "Pathoschild.ContentPatcher",
    "Immersive Farm 2 Remastered"
  ]
}
```

命中的 mod 在校验/加载之前就被过滤掉，既不会警告也不会加载。但别的 mod 若**依赖**它就会按常规依赖规则加载失败（SMAPI 会报 dependency missing/failed）——想留作可选依赖，得去改那个 mod 的 manifest。

启动时如果列表里有对不上任何已装 mod 的条目，SMAPI 会打 warning。

## 游戏内 / ADB 桥命令

```
mods list                          # 看当前被禁用的列表
mods disable <id 或文件夹>          # 加入 DisabledMods
mods enable <id 或文件夹>           # 从 DisabledMods 移除
rewrite_cache status               # 看缓存状态与 settings.json 路径
rewrite_cache on | off             # 切换 RewriteCache.Enabled
```

改动都在下次开游戏时生效（mod 在命令可用之前就已经加载完了）。

## 迁移

旧版的 rewrite cache 把自己的配置存在 `.smapi/rewrite-cache/settings.json`。新文件里没有 `RewriteCache` 时，系统会把旧文件里的 `{ Enabled, MaxSizeBytes }` 导入并删除旧文件，保证只有一处权威配置。
