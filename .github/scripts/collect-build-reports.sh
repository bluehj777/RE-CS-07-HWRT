#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY
# ==============================================================================
# 脚本名称：collect-build-reports.sh
# 作用说明：在固件编译结束后汇总诊断与性能报告至 build-reports/ 目录（供 Actions Artifact 下载排查）
# 包含内容：源码提交号、生效 .config、feeds 版本快照、Top 30 耗时包排行、ccache 命中率与宿主工具链实况
# ==============================================================================

set -euo pipefail

REPORT_DIR="${GITHUB_WORKSPACE:-$PWD}/build-reports"
mkdir -p "$REPORT_DIR"

# 1. 保存当前底包 Git Commit、最终生效的 .config 配置与各 feeds 源码版本信息
git rev-parse HEAD > "$REPORT_DIR/source-commit.txt"
if [ -f .config ]; then
	cp .config "$REPORT_DIR/config.txt"
fi
./scripts/feeds list -fs > "$REPORT_DIR/feeds.buildinfo"

# 2. 从 OpenWrt rules.mk 提取 staging_dir/host/bin 与 ccache 缓存目录路径
REPORT_PATHS=$(make --no-print-directory -s -f - TOPDIR="$PWD" ci-report-paths <<'MAKE'
include $(TOPDIR)/rules.mk
.PHONY: ci-report-paths
ci-report-paths:
	@printf '%s\n' '$(STAGING_DIR)/host/bin' '$(if $(call qstrip,$(CONFIG_CCACHE_DIR)),$(call qstrip,$(CONFIG_CCACHE_DIR)),$(TOPDIR)/.ccache)'
MAKE
)
RUST_BIN=${REPORT_PATHS%%$'\n'*}
CCACHE_DIR=${REPORT_PATHS#*$'\n'}
export CCACHE_DIR

# 3. 若上游提供 build-time-report.pl，则根据编译日志生成耗时最长的 Top 30 软件包排行榜
for TIME_LOG in "$REPORT_DIR"/*.tsv; do
	[ -f "$TIME_LOG" ] || continue
	if [ -f ./scripts/build-time-report.pl ]; then
		./scripts/build-time-report.pl -n 30 "$TIME_LOG" > "${TIME_LOG%.tsv}-report.txt" ||
			echo "Build time report unavailable for $TIME_LOG; raw events retained"
	fi
done

# 4. 导出 ccache 编译缓存命中率统计及 Rust / Go / Python3 宿主编译器版本核验信息
if [ -x ./staging_dir/host/bin/ccache ]; then
	./staging_dir/host/bin/ccache -s > "$REPORT_DIR/ccache.txt"
fi

if [ -x "$RUST_BIN/rustc" ]; then
	{
		readlink -f "$RUST_BIN/rustc"
		"$RUST_BIN/rustc" -vV
		"$RUST_BIN/cargo" --version
	} > "$REPORT_DIR/rust-after-build.txt"
fi

for GO_BIN in ./staging_dir/hostpkg/bin/go1.*; do
	[ -x "$GO_BIN" ] || continue
	readlink -f "$GO_BIN"
	"$GO_BIN" version
done > "$REPORT_DIR/go-after-build.txt"

if [ -x ./staging_dir/hostpkg/bin/python3 ]; then
	./staging_dir/hostpkg/bin/python3 -c \
		'import sys, sysconfig; print(sys.executable); print(sys.version); print(sysconfig.get_config_var("CONFIG_ARGS"))' \
		> "$REPORT_DIR/python-after-build.txt"
fi
