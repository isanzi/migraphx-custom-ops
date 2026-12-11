#!/bin/bash
# ============================================================================
# MIGraphX 自定义算子补丁集 · 应用/回滚
#
# 用法:
#   ./apply.sh                 # 应用全部补丁（幂等，已应用的跳过）
#   ./apply.sh --check         # 只检查，不改文件
#   ./apply.sh --revert        # 回滚全部补丁
#   ./apply.sh --only 0001     # 只处理某个编号
# ============================================================================
set -uo pipefail

SET_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC="${MGX_SRC:-/home/isanzi/work/rocm-dl/src/AMDMIGraphX-rocm-10.1}"
MODE="apply"
ONLY=""

while [ $# -gt 0 ]; do
  case "$1" in
    --check)  MODE="check"; shift ;;
    --revert) MODE="revert"; shift ;;
    --only)   ONLY="$2"; shift 2 ;;
    *)        SRC="$1"; shift ;;
  esac
done

echo "源码目录: $SRC"
echo "模式: $MODE"
echo

# 先做升级核对
bash "$SET_DIR/check-upgrade.sh" "$SRC" >/tmp/_mgxchk.txt 2>&1
CHK=$?
if [ $MODE = "apply" ] && [ $CHK -ne 0 ]; then
  echo "★ 升级核对未通过，中止。详情: /tmp/_mgxchk.txt"
  echo "  若确认要强行应用，用 ./apply.sh --force-apply"
  if [ "${1:-}" != "--force-apply" ] && [ "${FORCE:-0}" != "1" ]; then exit 2; fi
fi

fail=0
for p in "$SET_DIR"/patches/*.patch; do
  [ -e "$p" ] || continue
  num=$(basename "$p" | cut -d- -f1)
  [ -n "$ONLY" ] && [ "$num" != "$ONLY" ] && continue

  echo "--- $(basename "$p") ---"
  if patch -p1 --dry-run --reverse -d "$SRC" < "$p" >/dev/null 2>&1; then
    if [ "$MODE" = "revert" ]; then
      patch -p1 --reverse -d "$SRC" < "$p"
      echo "    已回滚"
    else
      echo "    已应用，跳过"
    fi
  elif patch -p1 --dry-run --forward -d "$SRC" < "$p" >/dev/null 2>&1; then
    if [ "$MODE" = "revert" ]; then
      echo "    未应用，无需回滚"
    elif [ "$MODE" = "check" ]; then
      echo "    可以应用"
    else
      patch -p1 --forward -d "$SRC" < "$p"
      echo "    已应用"
    fi
  else
    echo "    ✗ 上下文不匹配（上游已改该算子），跳过"
    fail=1
  fi
done

echo
if [ "$MODE" != "check" ]; then
  echo "下一步重编: cd /home/isanzi/work/rocm-dl/build && PATH=/opt/rocm-10.1/core-10.1/llvm/bin:\$PATH make -j8 migraphx_gpu"
  echo "然后重编所有 MXR（内核编译期 JIT 内嵌，旧 MXR 不会自动用新内核）"
fi
exit $fail