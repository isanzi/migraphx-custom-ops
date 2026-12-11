#!/bin/bash
# ============================================================================
# MIGraphX 自定义算子补丁集 · 升级前核对（只读）
#
# 用法: ./check-upgrade.sh [新源码目录]   （默认检查当前源码目录）
#
# 判据: 对每个补丁，比较「目标算子所在函数的 MD5」与「基线 MD5」：
#   - 函数未变 → 可安全补丁
#   - 函数已变 → 上游改过，必须人工比对新旧代码后再定
# ============================================================================
set -uo pipefail

SET_DIR="$(cd "$(dirname "$0")" && pwd)"
CUR_SRC="/home/isanzi/work/rocm-dl/src/AMDMIGraphX-rocm-10.1"
NEW_SRC="${1:-$CUR_SRC}"

echo "=============================================================="
echo " MIGraphX 自定义算子补丁集 · 升级核对"
echo "=============================================================="
echo
echo "【1】MIGraphX 版本"
[ -f "$NEW_SRC/CMakeLists.txt" ] && grep -o "rocm_setup_version(VERSION [0-9.]*)" "$NEW_SRC/CMakeLists.txt" | head -1 || echo "  未找到 CMakeLists.txt"
echo "  源码目录: $NEW_SRC"
echo

echo "【2】补丁清单与函数级核对"
RC=0
for p in "$SET_DIR"/patches/*.patch; do
  [ -e "$p" ] || continue
  num=$(basename "$p" | cut -d- -f1)
  meta="$SET_DIR/patches/$num.meta"
  [ -f "$meta" ] || { echo "  ⚠ $(basename "$p"): 缺 $num.meta，跳过"; continue; }

  . "$meta"        # 加载 REL / FUNC / BASE_FUNC_MD5

  echo "--------------------------------------------------------------"
  echo "$(basename "$p")"
  echo "  目标算子: $FUNC"
  echo "  目标文件: $REL"

  tgt="$NEW_SRC/$REL"
  if [ ! -f "$tgt" ]; then
    echo "  ✗ 文件不存在（路径变更或被移除）"
    RC=2; continue
  fi

  # 提取目标函数体的 MD5
  cur_md5=$(python3 "$SET_DIR/lib/extract_func_md5.py" "$tgt" "$FUNC" 2>/dev/null || echo "")
  if [ -z "$cur_md5" ]; then
    echo "  ⚠ 在新源码里找不到该函数（可能改名/重构）"
    RC=2; continue
  fi

  echo "  当前函数 MD5: ${cur_md5:0:12}"
  echo "  基线函数 MD5: ${BASE_FUNC_MD5:0:12}"

  if patch -p1 --dry-run --reverse -d "$NEW_SRC" < "$p" >/dev/null 2>&1; then
    echo "  ✓ 补丁已应用（如需重打请先 --revert）"
    [ "$cur_md5" = "$BASE_FUNC_MD5" ] && echo "  ⚠ 但函数内容等于基线，疑似补丁未真正生效，请检查" || true
  elif [ "$cur_md5" = "$BASE_FUNC_MD5" ]; then
    echo "  ✓ 函数未变 · 可以直接打"
  else
    echo "  ⚠ 函数已被上游修改 —— ★不要直接打★"
    echo ""
    echo "  建议:"
    echo "    1. 看上游改了什么:"
    echo "       diff -u <基线源码> $tgt"
    echo "    2. 若改动与本补丁优化不冲突 → 手工 rebase 补丁"
    echo "    3. 若上游已自行优化该处 → 评估是否还需要本补丁"
    RC=2
  fi
done

echo
echo "=============================================================="
if [ $RC -eq 0 ]; then
  echo " 汇总: 所有补丁目标函数未变，可以按需打补丁后重编。"
else
  echo " 汇总: 有补丁目标函数已被上游改动，★先评估再决定★"
fi
echo "=============================================================="
exit $RC