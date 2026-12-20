#!/usr/bin/env bash
# pack-smapi.sh — macOS / Linux 版 SMAPI-Anywhere (Android) 打包脚本
#
# 对应 Windows 专用的 scripts/pack-smapi.ps1 + src/PackSMAPIZip（.NET net8.0，依赖 Windows 的 PackSMAPIZip.exe）。
# 做的事完全一致：把 src/SMAPI/bin/Android 的构建产物按依赖清单拼成
#   SMAPI-Android-<version>/            （zip 顶层目录，与官方包一致）
#     ├── StardewModdingAPI.dll 等依赖
#     ├── 0Harmony.dll / 0Harmony.xml / MonoMod.Common.dll
#     └── smapi-internal/{config,metadata,blacklist}.json + i18n/*
# 然后压缩到 Artifacts/SMAPI-Android-<version>.zip（启动器 "Install SMAPI From Zip" 认这个名字）。
#
# 用法：
#   scripts/pack-smapi.sh                 # 直接用现有构建产物打包
#   scripts/pack-smapi.sh --build         # 先用 dotnet9 重新构建再打包（默认 BuildType=Debug）
#   scripts/pack-smapi.sh --build --build-type Release
#   scripts/pack-smapi.sh --out /tmp/x.zip
#
# 环境变量（仅 --build 用；默认指向本工作区的 03-构建工具链 / 05-反编译产物）：
#   WORKSPACE    默认 <仓库>/../..（即 Stardew-Valley 根目录）
#   BUILD_TYPE   默认 Debug（Release 才是官方 Nexus 语义，自研发布前需确认）
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WORKSPACE="${WORKSPACE:-$(cd "$REPO_ROOT/../.." && pwd)}"

BUILD=0
BUILD_TYPE="${BUILD_TYPE:-Debug}"
OUT_ZIP=""
BLACKLIST_URL="${SMAPI_BLACKLIST_URL:-https://smapi.io/SMAPI.blacklist.json}"
BLACKLIST_FILE="${SMAPI_BLACKLIST_FILE:-}"
BIN_DIR="$REPO_ROOT/src/SMAPI/bin/Android"

while [ $# -gt 0 ]; do
    case "$1" in
        --build) BUILD=1 ;;
        --build-type) BUILD_TYPE="${2:?}"; shift ;;
        --out) OUT_ZIP="${2:?}"; shift ;;
        --bin-dir) BIN_DIR="${2:?}"; shift ;;
        --blacklist) BLACKLIST_FILE="${2:?}"; shift ;;
        -h|--help) sed -n '2,23p' "$0"; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
    shift
done

DOTNET9="$WORKSPACE/03-构建工具链/dotnet9/dotnet"
[ -x "$DOTNET9" ] || DOTNET9="${DOTNET_ROOT:-}/dotnet"
ANDROID_SDK="${ANDROID_SDK:-$WORKSPACE/03-构建工具链/android-sdk}"
JDK_DIR="${JDK_DIR:-$WORKSPACE/03-构建工具链/jdk-17.0.2.jdk/Contents/Home}"
GAME_PATH="${GAME_PATH:-$WORKSPACE/05-反编译产物/1.6.15-程序集}"

# ---------- 1. 可选：构建 ----------
if [ "$BUILD" = 1 ]; then
    echo "[1/3] Building SMAPI (-c Android, BuildType=$BUILD_TYPE) ..."
    [ -x "$DOTNET9" ] || { echo "找不到 dotnet: $DOTNET9" >&2; exit 1; }
    export DOTNET_ROOT="$(dirname "$DOTNET9")"
    export DOTNET_CLI_HOME="${DOTNET_CLI_HOME:-$WORKSPACE/03-构建工具链/.dotnet-home}"
    export NUGET_PACKAGES="${NUGET_PACKAGES:-$WORKSPACE/03-构建工具链/.nuget/packages}"
    "$DOTNET9" build "$REPO_ROOT/src/SMAPI/SMAPI.csproj" -c Android \
        -p:Platform=ARM64 -p:BuildType="$BUILD_TYPE" \
        -p:GamePath="$GAME_PATH" \
        -p:AndroidSdkDirectory="$ANDROID_SDK" \
        -p:JavaSdkDirectory="$JDK_DIR" \
        -p:WarningLevel=0 \
        -p:NoWarn="XA0101%3BCS0436%3BCA1416%3BCS0809%3BNU1701" \
        --nologo
fi

# ---------- 2. 读取版本号 ----------
SMAPI_DLL="$BIN_DIR/StardewModdingAPI.dll"
[ -f "$SMAPI_DLL" ] || { echo "找不到构建产物: $SMAPI_DLL（先构建，或加 --build）" >&2; exit 1; }

RAW_VERSION="$(grep -oE 'RawApiVersion *= *"[^"]+"' "$REPO_ROOT/src/SMAPI/Constants.cs" | head -1 | sed -E 's/.*"([^"]+)"/\1/')"
PATCH_NUM="$(grep -oE 'AndroidPatchNumber *= *"[^"]+"' "$REPO_ROOT/src/SMAPI/Constants.Android.cs" | head -1 | sed -E 's/.*"([^"]+)"/\1/')"
[ -n "$RAW_VERSION" ] && [ -n "$PATCH_NUM" ] || { echo "无法从 Constants*.cs 解析版本号" >&2; exit 1; }
VERSION="${RAW_VERSION}.${PATCH_NUM}"
FOLDER="SMAPI-Android-${VERSION}"

BUILD_INFO="$REPO_ROOT/src/SMAPI/obj/Android/AndroidBuildInfo.g.cs"
BUILD_CODE="unknown"; BUILT_TYPE="unknown"
if [ -f "$BUILD_INFO" ]; then
    BUILD_CODE="$(grep -oE 'BuildCode *= *"[^"]+"' "$BUILD_INFO" | head -1 | sed -E 's/.*"([^"]+)"/\1/')"
    BUILT_TYPE="$(grep -oE 'BuildType *= *"[^"]+"' "$BUILD_INFO" | head -1 | sed -E 's/.*"([^"]+)"/\1/')"
fi

# ---------- 3. 组装暂存目录 ----------
echo "[2/3] Staging $FOLDER (version $VERSION, build $BUILD_CODE-$BUILT_TYPE) ..."
STAGE_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/smapi-pack.XXXXXX")"
trap 'rm -rf "$STAGE_ROOT"' EXIT
STAGE="$STAGE_ROOT/$FOLDER"
mkdir -p "$STAGE/smapi-internal"

# 3a. dependencies.txt 里的依赖（官方清单 17 行；本 fork 无 VdfConverter.dll，缺的跳过）
MISSING=""
ADDED=0
while IFS= read -r dep || [ -n "$dep" ]; do
    dep="$(printf '%s' "$dep" | tr -d '\r' | xargs)"
    [ -z "$dep" ] && continue
    if [ -f "$BIN_DIR/$dep" ]; then
        cp -p "$BIN_DIR/$dep" "$STAGE/$dep"
        ADDED=$((ADDED + 1))
    else
        MISSING="$MISSING $dep"
    fi
done < "$REPO_ROOT/src/PackSMAPIZip/dependencies.txt"
[ -n "$MISSING" ] && echo "  注意：以下依赖在构建产物中不存在，已跳过:$MISSING"

# 3b. 运行时补丁库（官方包里不在 dependencies.txt，但缺了启动即崩）
for f in 0Harmony.dll 0Harmony.xml MonoMod.Common.dll; do
    [ -f "$BIN_DIR/$f" ] || { echo "缺少必需文件: $BIN_DIR/$f" >&2; exit 1; }
    cp -p "$BIN_DIR/$f" "$STAGE/$f"
    ADDED=$((ADDED + 1))
done

# 3c. smapi-internal
cp -R "$BIN_DIR/i18n" "$STAGE/smapi-internal/i18n"
cp -p "$BIN_DIR/SMAPI.config.json" "$STAGE/smapi-internal/config.json"
cp -p "$BIN_DIR/SMAPI.metadata.json" "$STAGE/smapi-internal/metadata.json"

# blacklist.json（恶意 mod 黑名单）：优先用本地指定文件，否则从 smapi.io 拉；拉不到则省略（SMAPI 启动时会自动重新同步）
BL_TMP=""
if [ -z "$BLACKLIST_FILE" ]; then
    BL_TMP="$(mktemp "${TMPDIR:-/tmp}/smapi-blacklist.XXXXXX")"
    if curl -fsSL --max-time 30 -o "$BL_TMP" "$BLACKLIST_URL"; then
        BLACKLIST_FILE="$BL_TMP"
    else
        echo "  警告：无法从 $BLACKLIST_URL 获取 blacklist.json，本次包中省略（启动后会自动同步）"
        rm -f "$BL_TMP"; BL_TMP=""
    fi
fi
if [ -n "$BLACKLIST_FILE" ] && [ -s "$BLACKLIST_FILE" ]; then
    cp -p "$BLACKLIST_FILE" "$STAGE/smapi-internal/blacklist.json"
fi

# 清理 macOS 垃圾文件
find "$STAGE" -name '.DS_Store' -delete

# ---------- 4. 打包 ----------
mkdir -p "$REPO_ROOT/Artifacts"
[ -n "$OUT_ZIP" ] || OUT_ZIP="$REPO_ROOT/Artifacts/${FOLDER}.zip"
rm -f "$OUT_ZIP"
echo "[3/3] Packing -> $OUT_ZIP"
( cd "$STAGE_ROOT" && zip -q -r -X "$OUT_ZIP" "$FOLDER" )

FILE_COUNT="$(find "$STAGE" -type f | wc -l | tr -d ' ')"
ZIP_SIZE="$(stat -f%z "$OUT_ZIP" 2>/dev/null || stat -c%s "$OUT_ZIP")"
ZIP_SHA="$(shasum -a 256 "$OUT_ZIP" | awk '{print $1}')"
DLL_SHA="$(shasum -a 256 "$SMAPI_DLL" | awk '{print $1}')"

echo "done."
echo "  files : $FILE_COUNT"
echo "  zip   : $OUT_ZIP ($ZIP_SIZE bytes)"
echo "  sha256(zip) : $ZIP_SHA"
echo "  sha256(dll) : $DLL_SHA"