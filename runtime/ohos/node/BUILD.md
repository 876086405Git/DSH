# 鸿蒙专用 `libnode.so` 与 HAP 原生库构建

在 Linux x86_64 宿主上交叉构建 OpenHarmony arm64 `libnode.so` 及配套原生库集合（供 `app/ohos/README.md` 与 `tooling/ohos/build-hap.sh` 消费）。离线构建与 ELF 审计不替代真机加载验证。

## 固定输入与宿主工具链

- **Node 24.22.1**：[node-v24.22.1.tar.xz](https://nodejs.org/dist/v24.22.1/node-v24.22.1.tar.xz)（SHA-256 `4f5379796280cdaeb0c2f358fd04b6a16cc4fb7dfa83b5a8c91a9d963b435231`）与同版本宿主 `node`。
- **OpenHarmony Native SDK API 26（26.0.0.38）**：仅使用其 sysroot、`ld.lld` 与 LLVM binutils（不用其自带 clang 15：无法编译 Node 24 `deps/ada` 的 C++20 ranges 与 `deps/zlib/crc32_simd.c`）。
- **LLVM 23.1.1**：[llvm-project-23.1.1.src.tar.xz](https://github.com/llvm/llvm-project/releases/download/llvmorg-23.1.1/llvm-project-23.1.1.src.tar.xz)（SHA-256 `ebe9be46fe8756d58c5b198ffad0fa2a766257add81a4dc52179bfacc7888ee6`）及宿主 `clang 23.1.1`、GCC 12.2+、Python 3.12+、GNU make/patch、CMake、Ninja。
- **内置 Undici 补丁**：`build-node.py` 调用 `tooling/ohos/prepare-node-fetch.mjs`（使用 `build-tools/` 锁定的 `esbuild@0.27.3`）修补内置 Undici 7.30.1 的 `FormData` 307/308 重定向重放（`patch-undici.mjs`）与响应体取消原因，并核对内嵌 bundle。

## 构建命令

`--work` 与 `--output` 必须是新目录；`ohos-llvm-runtimes` 可在同版本 clang 下复用。

```sh
# 1. 准备 build-tools 并自检构建脚本
npm ci --ignore-scripts --no-audit --no-fund --prefix runtime/ohos/node/build-tools
python3 runtime/tests/ohos/node-build.py --source /absolute/pristine-node-v24.22.1

# 2. 构建静态 C++ 运行库（libc++ / libc++abi / libunwind / compiler-rt）
python3 runtime/ohos/node/build-runtimes.py \
  --sdk-native /absolute/sdk/native --clang /usr/bin/clang \
  --source-archive /absolute/llvm-project-23.1.1.src.tar.xz \
  --work /absolute/new-runtimes-build --output /absolute/ohos-llvm-runtimes --jobs 4

# 3. 交叉编译 libnode.so（建议 -j4 并限制内存，V8 单编译进程约占 1.8 GB）
python3 runtime/ohos/node/build-node.py \
  --sdk-native /absolute/sdk/native --clang /usr/bin/clang \
  --cxx-runtime /absolute/ohos-llvm-runtimes \
  --source-archive /absolute/node-v24.22.1.tar.xz \
  --host-node /absolute/node-v24.22.1-linux-x64/bin/node \
  --work /absolute/new-node-ohos-build --output /absolute/new-node-ohos-artifacts --jobs 4

# 4. 构建并审计完整 HAP 原生库集合（输出即 DSH_OHOS_NATIVE_LIBS）
python3 runtime/ohos/native/build-hap-libs.py \
  --sdk-native /absolute/sdk/native --clang /usr/bin/clang++ \
  --cxx-runtime /absolute/ohos-llvm-runtimes \
  --libnode-output /absolute/new-node-ohos-artifacts \
  --node-source /absolute/pristine-node-v24.22.1 \
  --flock-package /absolute/node-addon-system-0.1.2 \
  --loader-source /absolute/dsh-node-addon-require-builtin-a58d3599 \
  --node-addon-api /absolute/node-addon-api-8.9.2 \
  --work /absolute/new-hap-libs-build --output /absolute/hap-libs/arm64-v8a
```

## 关键构建配置与五处 Node 源码补丁（`node24-ohos.diff`）

- **配置**：`--dest-os=openharmony --dest-cpu=arm64 --cross-compiling --shared`、`--v8-options=--jitless`、`small-icu`（`root,en`）、禁用 `NODE_OPTIONS` / Inspector / 快照、保留内置 SQLite/zstd/OpenSSL、静态链入 LLVM 23 C++ 运行库（不依赖 `libc++_shared.so`）、嵌入 `runtime/ohos/host/{node_runner.cpp,publication_binding.cc}`（与 Node 同步关闭 RTTI）、`-Bsymbolic-functions` + `NODELETE` + 默认拒绝导出表 `libnode-exports.map`。
- **五处补丁**（除第 1 项外均受 `__OHOS__ && DSH_GO_EMBEDDED_RUNTIME` 守卫，不影响 Linux/Android）：
  1. `configure.py`：OpenHarmony 共享库后缀使用 `.so`（SONAME `libnode.so`）。
  2. `deps/uv/src/unix/linux.c`：`uv__use_io_uring` 直接返回 0（使用 epoll，避免 seccomp 触发 SIGSYS）。
  3. `src/node.cc`：初始化传入 `kNoStdioInitialization`、`kNoDefaultSignalHandling`、`kNoAdjustResourceLimits` 保留宿主进程设置。
  4. `NodeMainInstance::Run`：安装 `SetProcessExitHandler`，将普通 JS `process.exit()` 收敛为停止当前引擎而非杀掉整个 App 进程（OOM/abort/原生崩溃仍不可隔离）。
  5. `deps/v8/src/wasm/pgo.h`：补 `#include <atomic>` 以适配 libc++ 23。

## N-API 隔离铁律（宿主与原生 Addon 必读）

ArkTS 的 `libace_napi.z.so` 在同进程导出同名但不兼容的 `napi_*`，OpenHarmony 普通应用不可用 linker namespace 隔离，因此全链路采用符号改名（`napi-rename.h` 由 `gen-napi-rename.py --check` 校验，覆盖全部 161 个 Node-API 函数）：

| 组件 | 编译规则 | 符号边界 |
|---|---|---|
| `libnode.so` | 全程 `-include napi-rename.h`，受 `libnode-exports.map` 约束 | 仅导出 161 个 `dsh_napi_*`/`dsh_node_api_*`、`dsh_node_start`/`dsh_node_stop` 及 `require-builtin` 必需的 6 个 V8/Realm 符号；绝不导出 `napi_*`/`uv_*`/`std::*` |
| 所有 Node `.node` addon | **必须** `-include runtime/ohos/node/napi-rename.h` + `-Wl,-z,defs` 链接 `libnode.so` | 导入 `dsh_napi_*`，严禁导入原名 `napi_*` 或依赖 `libc++_shared.so`（`napi_register_module_v1` 入口名保持不变）；C++ addon 须用 clang 23 + `--cxx-runtime` |
| `libdsh_host.so` | 不 force-include，用 Ark `napi/native_api.h` | 使用 `libace_napi.z.so` 的真 `napi_*`，仅经 C 函数 `dsh_node_start`/`dsh_node_stop` 进入 Node |

`build-hap-libs.py` 会输出 `audit.json` 对五库（`libnode.so`、`libdsh_host.so`、`libdsh_flock.so`、`libdsh_require_builtin.so`、`libc++_shared.so`）执行全量 NEEDED 闭包、强导入解析、RUNPATH 与 N-API 隔离审计；`tooling/ohos/build-hap.sh` 仅复制前三者进入 `entry/libs/arm64-v8a`（`libdsh_host.so` 由 hvigor 通过 `entry/src/main/cpp/CMakeLists.txt` 现编）。
