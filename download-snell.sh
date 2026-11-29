#!/bin/bash

# Snell 下载脚本
# 用法: ./download-snell.sh <版本号>
# 示例: ./download-snell.sh 5.0.1 或 ./download-snell.sh v5.0.1

set -euo pipefail

INPUT_VERSION="${1:-}"
if [ -z "$INPUT_VERSION" ]; then
    echo "❌ 错误: 请指定版本号"
    echo ""
    echo "用法: $0 <版本号>"
    echo "示例: $0 5.0.1 或 $0 v5.0.1"
    echo ""
    echo "获取最新版本号: https://kb.nssurge.com/surge-knowledge-base/zh/release-notes/snell"
    exit 1
fi

# 确保版本号有 v 前缀
VERSION="v${INPUT_VERSION#v}"

PLATFORMS=("amd64" "i386" "aarch64" "armv7l")
BASE_URL="https://dl.nssurge.com/snell"
BACKUP_BASE_URL="https://raw.githubusercontent.com/cary17/Snell/main/Version"
DIR="Version/${VERSION}"

# 创建目录
echo "📁 创建目录: ${DIR}"
mkdir -p "${DIR}"

echo ""
echo "🚀 开始下载 Snell ${VERSION}"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

SUCCESS_COUNT=0
FAIL_COUNT=0
VERIFIED=()

# 下载所有平台
for platform in "${PLATFORMS[@]}"; do
    FILE="snell-server-${VERSION}-linux-${platform}.zip"
    OFFICIAL_URL="${BASE_URL}/${FILE}"
    BACKUP_URL="${BACKUP_BASE_URL}/${VERSION}/${FILE}"
    OUTPUT="${DIR}/${FILE}"
    
    printf "%-10s " "[${platform}]"
    
    if [ -f "${OUTPUT}" ]; then
        if unzip -tq "${OUTPUT}" >/dev/null; then
            echo "⚠️  已存在且通过 ZIP 校验，跳过下载"
            VERIFIED+=("${OUTPUT}")
            ((SUCCESS_COUNT+=1))
        else
            echo "❌ 已存在的归档无法通过 ZIP 校验，未纳入提交提示" >&2
            ((FAIL_COUNT+=1))
        fi
        continue
    fi
    
    # 优先从官方下载
    echo ""
    echo "  📡 尝试官方源: ${OFFICIAL_URL}"
    if wget -q --show-progress --timeout=30 --tries=3 -O "${OUTPUT}" "${OFFICIAL_URL}" 2>&1; then
        unzip -tq "${OUTPUT}" >/dev/null || { rm -f "${OUTPUT}"; ((FAIL_COUNT+=1)); continue; }
        VERIFIED+=("${OUTPUT}")
        SIZE=$(du -h "${OUTPUT}" | cut -f1)
        echo "  ✅ 官方源下载成功 (${SIZE})"
        ((SUCCESS_COUNT+=1))
        continue
    fi
    
    # 官方失败，从备份源下载
    echo "  ⚠️  官方源下载失败，尝试备份源..."
    echo "  📡 备份源: ${BACKUP_URL}"
    if wget -q --show-progress --timeout=30 --tries=3 -O "${OUTPUT}" "${BACKUP_URL}" 2>&1; then
        unzip -tq "${OUTPUT}" >/dev/null || { rm -f "${OUTPUT}"; ((FAIL_COUNT+=1)); continue; }
        VERIFIED+=("${OUTPUT}")
        SIZE=$(du -h "${OUTPUT}" | cut -f1)
        echo "  ✅ 备份源下载成功 (${SIZE})"
        ((SUCCESS_COUNT+=1))
        continue
    fi
    
    # 全部失败
    echo "  ❌ 所有源均下载失败"
    rm -f "${OUTPUT}"
    ((FAIL_COUNT+=1))
done

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

# 显示结果
if [ $FAIL_COUNT -eq 0 ]; then
    echo "✅ 全部下载成功！($SUCCESS_COUNT/$((SUCCESS_COUNT + FAIL_COUNT)))"
else
    echo "⚠️  部分下载失败 (成功: $SUCCESS_COUNT, 失败: $FAIL_COUNT)"
fi

echo ""
echo "📦 文件列表:"
ls -lh "${DIR}/" 2>/dev/null | tail -n +2 || echo "  (无文件)"

echo ""
echo "💡 下一步:"
echo "  1. 验证文件: unzip -t ${DIR}/snell-server-${VERSION}-linux-amd64.zip"
echo "  2. 本地构建: docker build --build-arg SNELL_VERSION=${VERSION} -t snell:${VERSION} ."
if ((${#VERIFIED[@]})); then
    printf '  3. 暂存通过 ZIP 校验的归档: git add -f --'
    printf ' %q' "${VERIFIED[@]}"
    printf '\n'
fi
