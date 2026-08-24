#!/bin/bash
# =============================================================================
# setup_can.sh — CAN 接口初始化（单臂 / 多臂统一入口）
#
# 用法:
#   bash scripts/setup_can.sh                     # 激活全部检测到的 CAN 接口
#   bash scripts/setup_can.sh can0                # 只激活 can0（不存在时自动重命名第一个接口）
#   bash scripts/setup_can.sh --bitrate 500000    # 自定义 bitrate
#   bash scripts/setup_can.sh --expect 2          # 期望至少检测到 2 个接口
#   bash scripts/setup_can.sh can0 --bitrate 500000  # 只激活 can0 + 自定义 bitrate
# =============================================================================

set -euo pipefail

# ======================== 配置 ========================
BITRATE="1000000"
EXPECTED_COUNT=0   # 0 表示不限制数量
TARGET_IFACE=""    # 空 = 全部; 非空 = 只激活指定接口

# 解析命令行参数
while [[ $# -gt 0 ]]; do
    case "$1" in
        --bitrate)  BITRATE="$2"; shift 2 ;;
        --expect)   EXPECTED_COUNT="$2"; shift 2 ;;
        --*)        echo "未知选项: $1"; exit 1 ;;
        *)
            if [[ -z "$TARGET_IFACE" ]]; then
                TARGET_IFACE="$1"
            else
                BITRATE="$1"   # 兼容: setup_can.sh can0 500000
            fi
            shift
            ;;
    esac
done

# 颜色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

info()  { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
err()   { echo -e "${RED}[ERROR]${NC} $*"; }

# ======================== 前置检查 ========================
echo "============================================"
if [[ -n "$TARGET_IFACE" ]]; then
    echo "  CAN 接口初始化 (单接口: $TARGET_IFACE)"
else
    echo "  CAN 接口初始化 (全部)"
fi
echo "  Bitrate: ${BITRATE}"
if [ "$EXPECTED_COUNT" -gt 0 ]; then
    echo "  期望接口数: >= ${EXPECTED_COUNT}"
fi
echo "============================================"
echo ""

# 检查工具
for tool in ip ethtool; do
    if ! command -v "$tool" &>/dev/null; then
        err "$tool 未安装，请先安装: sudo apt install $tool"
        exit 1
    fi
done

# 检查 root 权限
if [ "$EUID" -ne 0 ]; then
    info "需要 sudo 权限来配置网络接口..."
    exec sudo bash "$0" "$@"
fi

# ======================== 检测 CAN 设备 ========================
info "检测 CAN 接口..."

CAN_IFACES=$(ip -br link show type can 2>/dev/null | awk '{print $1}' | sort)
CAN_COUNT=$(echo "$CAN_IFACES" | grep -c . 2>/dev/null || echo 0)

if [ "$CAN_COUNT" -eq 0 ]; then
    err "未检测到任何 CAN 接口，请检查 USB-CAN 适配器是否插入"
    exit 1
fi

info "检测到 ${CAN_COUNT} 个 CAN 接口:"
for iface in $CAN_IFACES; do
    usb_addr=$(ethtool -i "$iface" 2>/dev/null | grep "bus-info" | awk '{print $2}')
    info "  $iface -> USB: ${usb_addr:-unknown}"
done

if [ "$EXPECTED_COUNT" -gt 0 ] && [ "$CAN_COUNT" -lt "$EXPECTED_COUNT" ]; then
    warn "检测到 ${CAN_COUNT} 个 CAN 接口 (期望至少 ${EXPECTED_COUNT} 个)"
    warn "请确认所有 USB-CAN 适配器都已插入"
fi

echo ""

# ======================== 确定激活目标 ========================
if [[ -n "$TARGET_IFACE" ]]; then
    # 单接口模式: 如果目标不存在, 尝试重命名第一个检测到的接口
    if ! echo "$CAN_IFACES" | grep -qw "$TARGET_IFACE"; then
        FIRST_CAN=$(echo "$CAN_IFACES" | head -1)
        warn "$TARGET_IFACE 不存在，将 $FIRST_CAN 重命名为 $TARGET_IFACE"
        ip link set "$FIRST_CAN" down 2>/dev/null || true
        ip link set "$FIRST_CAN" name "$TARGET_IFACE" 2>/dev/null || {
            err "重命名失败: $FIRST_CAN -> $TARGET_IFACE"
            exit 1
        }
        ok "  $FIRST_CAN -> $TARGET_IFACE"
    fi
    ACTIVATE_LIST="$TARGET_IFACE"
else
    # 全部模式
    ACTIVATE_LIST="$CAN_IFACES"
fi

# ======================== 激活接口 ========================
info "配置并激活 CAN 接口 (bitrate=$BITRATE)..."

ACTIVATED=0
FAILED=0

for iface in $ACTIVATE_LIST; do
    # 先 down
    ip link set "$iface" down 2>/dev/null || true
    # 设置 bitrate
    if ! ip link set "$iface" type can bitrate "$BITRATE" 2>/dev/null; then
        err "  $iface: 设置 bitrate 失败"
        FAILED=$((FAILED + 1))
        continue
    fi
    # up
    if ip link set "$iface" up 2>/dev/null; then
        ok "  $iface 已激活, bitrate=$BITRATE"
        ACTIVATED=$((ACTIVATED + 1))
    else
        err "  $iface 激活失败"
        FAILED=$((FAILED + 1))
    fi
done

echo ""

# ======================== 验证 ========================
info "验证最终状态..."
echo ""

ALL_OK=true
for iface in $ACTIVATE_LIST; do
    usb_addr=$(ethtool -i "$iface" 2>/dev/null | grep "bus-info" | awk '{print $2}')
    state=$(ip -br link show "$iface" | awk '{print $2}')
    actual_bitrate=$(ip -details link show "$iface" | grep -oP 'bitrate \K\d+')

    if [ "$state" = "UP" ] && [ "$actual_bitrate" = "$BITRATE" ]; then
        ok "  ✓ $iface | USB: ${usb_addr:-unknown} | 状态: $state | Bitrate: $actual_bitrate"
    else
        err "  ✗ $iface | USB: ${usb_addr:-unknown} | 状态: ${state:-DOWN} | Bitrate: ${actual_bitrate:-N/A}"
        ALL_OK=false
    fi
done

echo ""
echo "============================================"
if [ "$ALL_OK" = true ] && [ "$ACTIVATED" -gt 0 ]; then
    echo -e "  ${GREEN}✓ CAN 接口初始化成功 (${ACTIVATED} 个)${NC}"
else
    echo -e "  ${YELLOW}⚠ 部分接口未就绪，请检查硬件连接${NC}"
fi
echo "============================================"

# 如果有失败的接口，返回非零退出码
[ "$FAILED" -eq 0 ] && [ "$ACTIVATED" -gt 0 ]
