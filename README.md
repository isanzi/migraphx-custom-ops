# MIGraphX 自定义算子补丁集

本机 MIGraphX 的自定义算子/内核优化补丁集中管理。
**升级 MIGraphX 后必须先核对目标算子是否被上游修改过，再决定要不要打。**

基线版本: MIGraphX **2.18.0** (ROCm 10.1, gfx1103)
源码: `~/work/rocm-dl/src/AMDMIGraphX-rocm-10.1`

## 快速用法

```bash
cd ~/work/rocm-dl/migraphx-custom-ops

./check-upgrade.sh          # ① 升级后先核对（只读，不改文件）
./apply.sh --check          # ② 看各补丁能不能打
./apply.sh                  # ③ 应用（幂等）
./apply.sh --revert         # 回滚

# 重编（应用后必须做）
cd ~/work/rocm-dl/build
PATH=/opt/rocm-10.1/core-10.1/llvm/bin:$PATH make -j8 migraphx_gpu
```

---

## 补丁清单

### 0001 · NMS 位图掩码 + 选择性同步

| 项 | 内容 |
|---|---|
| **替代对象** | MIGraphX 自带 `gpu::nms_filter`（`NonMaxSuppression` 三段流水线的中间段） |
| 目标函数 | `nms_filter_per_block` in `nonmaxsuppression.hpp` |
| 目标文件 | `src/targets/gpu/kernels/include/migraphx/kernels/nonmaxsuppression.hpp` |
| 基线函数 MD5 | `a52a4fe9c48a43bb4e63082aa1dec2f3` |
| 性质 | **替换** MIGraphX 原有实现（非新增算子） |

**优化内容**

1. **位图化 removed 掩码**：`uint8_t removed[NumBoxes]` → `uint32_t removed_bits[(NumBoxes+31)/32]`
   - 官方源码内联 TODO：`// TODO: use bits for removed mask`
   - shared memory 从 1001 B 降到 128 B
   - 写入必须 **word-parallel**（每线程独占一个 32 位 word），否则同一 word 多线程 `|=` 有写竞争
2. **选择性同步**：只对产生写入的贪心迭代做 `__syncthreads()`
   - `pred(i)` 只读 block-shared 状态 → 分支块内统一
   - 被跳过的迭代零写入 → 无需 barrier
   - 每个写入迭代末尾仍保留完整 barrier

**实测收益**（真实图片 bus.jpg，60 次中位）

| 版本 | 全帧 | 累计 |
|---|---|---|
| 原版 | 13.462 ms | — |
| +位图 | 13.171 ms | −2.2% |
| +选择性同步 | **12.958 ms** | **−3.7%** |

`nms_filter_kernel` 机器码: 9,200 B / 1,030 指令 → 11,248 B / 1,474 指令。

**正确性**: 与 ONNX `NonMaxSuppression` 严格等价。有效框 5 个，坐标/类别逐位相同；
唯一差异是 2 处 conf 差 `0.0009765625`（= 2⁻¹⁰，fp16 在 0.88 附近 2 个 ulp）。

**升级核对要点**

升级后若 `check-upgrade.sh` 报函数已变，重点看上游是否改了：
- `nms_filter_per_block` 的贪心循环结构（是否已自行消除同步）
- `removed` 的存储方式（是否已改位图 —— 若上游已实现，本补丁可废弃）
- `block_sync_copy_index_if_n` 的语义（本补丁已不再调用它，但如果上游改了它的同步语义需重新评估）

---

## 判据：自定义算子是否真的生效

`lowering.cpp:463` 的 `add_nms_op()` 把 ONNX `NonMaxSuppression` **固定** lowering 到
`gpu::nms_sort → gpu::nms_filter → gpu::nms_compact`，没有开关、没有环境变量。

验证方法（不要只看「编译成功」）：

```bash
# 拆出 kernel 机器码，对比指令特征
python3 ~/work/mxr-inspect/mxr_instr.py kernels <your.mxr> 20
```

位图版特征：`s_or_b32` / `s_and_b32` 指令显著增多（原版几乎没有）。

---

## 新增补丁的流程

1. 补丁命名: `patches/000N-<简述>.patch`
2. 生成元数据 `patches/000N.meta`:
   ```bash
   REL="<相对源码根的路径>"
   FUNC="<被修改的函数名>"
   BASE_FUNC_MD5="$(python3 lib/extract_func_md5.py <基线文件> <函数名>)"
   ```
3. 在本文件「补丁清单」加一节，**必须写清替代对象**
4. 跑 `./check-upgrade.sh` 确认能正确识别
5. 记录实测收益与验证方法

## 升级 MIGraphX 的标准流程

1. 装新版 deb → 系统库变成官方原版，本地补丁**全部失效**
2. 同步源码到新版本（`~/work/rocm-dl/src/`）
3. **`./check-upgrade.sh`** —— 逐补丁核对目标函数是否被上游改过
4. 报「函数已变」的补丁：**先 `diff` 看上游改了什么，评估冲突，再决定打不打**
   - 上游已自行优化 → 废弃该补丁
   - 不冲突 → rebase 补丁
   - 冲突 → 手工合并后重新生成补丁
5. `./apply.sh` 应用 + 重编 `migraphx_gpu`
6. **重编所有 MXR**（内核编译期 JIT 内嵌，旧 MXR 不会自动用新内核）
7. 用原版/新版逐框比对复验