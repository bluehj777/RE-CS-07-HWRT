#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY
# ==============================================================================
# 脚本名称：prepare-build-host.sh
# 作用说明：复用 GitHub Actions Runner 预装的宿主工具链以大幅缩短编译时间（当前目录：./wrt/）
# 加速项：
#   1. 复用 Runner 自带 Go 编译器引导 OpenWrt feeds 中的 Golang，省去从零源码自举编译
#   2. 禁用宿主端 host-python3 的 PGO 性能剖析优化编译（不影响路由器端目标 Python 性能）
#   3. 对 Runner 预装的 LLVM/Clang 执行 BPF 编译冒烟验证，并直接用于内核/软件包 eBPF 编译
# ==============================================================================

set -euo pipefail

# 1. 检测 Runner 预装的 Go 根目录，并写入 .config 作为外部引导编译器
GO_ROOT=$(go env GOROOT)
test -x "$GO_ROOT/bin/go"

sed -i '/^CONFIG_GOLANG_BUILD_BOOTSTRAP=/d; /^# CONFIG_GOLANG_BUILD_BOOTSTRAP is not set$/d; /^CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT=/d' .config
printf '# CONFIG_GOLANG_BUILD_BOOTSTRAP is not set\nCONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT="%s"\n' "$GO_ROOT" >> .config

# 2. 关闭宿主端 Python3 的 PGO (--enable-optimizations -> --disable-optimizations)，节省数分钟宿主构建耗时
PYTHON_MAKEFILE=feeds/packages/lang/python/python3/Makefile
if [ -f "$PYTHON_MAKEFILE" ]; then
	sed -i '/^HOST_CONFIGURE_ARGS[[:space:]]*+=/,/^$/s/--enable-optimizations/--disable-optimizations/' "$PYTHON_MAKEFILE"
	HOST_PYTHON_ARGS=$(make --no-print-directory -s \
		-C feeds/packages/lang/python/python3 -f Makefile -f - TOPDIR="$PWD" ci-host-python-args <<'MAKE'
.PHONY: ci-host-python-args
ci-host-python-args:
	@printf '%s\n' '$(HOST_CONFIGURE_ARGS)'
MAKE
)
	case " $HOST_PYTHON_ARGS " in
		*" --enable-optimizations "*)
			echo "failed to disable host Python PGO" >&2
			exit 1
			;;
		*" --disable-optimizations "*) ;;
		*)
			echo "host Python configure arguments do not expose an optimization setting" >&2
			exit 1
			;;
	esac
fi

# 3. 校验 Runner 预装的 LLVM 工具集完整性，并执行一次真实的 bpfel 字节码编译冒烟测试
LLVM_ROOT=$(llvm-config --prefix)
for tool in clang llc opt llvm-dis llvm-strip; do
	test -x "$LLVM_ROOT/bin/$tool"
done
LLVM_SMOKE="${RUNNER_TEMP:-/tmp}/wrt-bpf-smoke"
mkdir -p "$LLVM_SMOKE"
printf 'int wrt_bpf_smoke(void) { return 0; }\n' > "$LLVM_SMOKE/smoke.c"
"$LLVM_ROOT/bin/clang" --target=bpfel -O2 -emit-llvm -c \
	"$LLVM_SMOKE/smoke.c" -o "$LLVM_SMOKE/smoke.bc"
"$LLVM_ROOT/bin/opt" -O2 -mtriple=bpfel \
	< "$LLVM_SMOKE/smoke.bc" > "$LLVM_SMOKE/smoke.opt"
"$LLVM_ROOT/bin/llvm-dis" \
	< "$LLVM_SMOKE/smoke.opt" > "$LLVM_SMOKE/smoke.S"
"$LLVM_ROOT/bin/llc" -march=bpfel -mcpu=v3 -filetype=obj \
	-o "$LLVM_SMOKE/smoke.o" < "$LLVM_SMOKE/smoke.S"
"$LLVM_ROOT/bin/llvm-strip" --strip-debug "$LLVM_SMOKE/smoke.o"

# 将验证通过的宿主 LLVM 路径写入 .config，避免 OpenWrt 从头编译庞大耗时的 llvm-bpf 工具链
sed -i '/^CONFIG_BPF_TOOLCHAIN_/d; /^# CONFIG_BPF_TOOLCHAIN_.* is not set$/d' .config
printf 'CONFIG_BPF_TOOLCHAIN_HOST=y\nCONFIG_BPF_TOOLCHAIN_HOST_PATH="%s"\n' "$LLVM_ROOT" >> .config

# 4. 记录宿主工具链版本摘要至构建报告目录
REPORT_DIR="${GITHUB_WORKSPACE:-$PWD}/build-reports"
mkdir -p "$REPORT_DIR"
{
	"$GO_ROOT/bin/go" version
	printf 'Go bootstrap root: %s\n' "$GO_ROOT"
	if [ -n "${HOST_PYTHON_ARGS:-}" ]; then
		printf 'Host Python PGO: disabled\n'
	else
		printf 'Host Python PGO: not applicable\n'
	fi
	printf 'BPF LLVM prefix: %s\n' "$LLVM_ROOT"
	"$LLVM_ROOT/bin/clang" --version
} | tee "$REPORT_DIR/host-toolchains.txt"
