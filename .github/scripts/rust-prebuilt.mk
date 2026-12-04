# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY
# ==============================================================================
# 文件名称：rust-prebuilt.mk
# 作用说明：由 prepare-rust.sh 动态注入至 feeds/packages/lang/rust/ci-prebuilt.mk
#           保持 OpenWrt 正常的 host stamp 状态流转，跳过源码下载与编译，直接软链接宿主预装 Rust 工具链
# ==============================================================================

# 清空源码包名与下载链接，跳过 make download 下载庞大的 rustc 源码包
PKG_SOURCE:=
PKG_SOURCE_URL:=

# 覆盖宿主准备与配置阶段为空操作
define Host/Prepare
endef

define Host/Configure
endef

# 编译阶段仅校验宿主 rustc 可正常调用
define Host/Compile
	"$(CI_RUST_ROOT)/bin/rustc" --version
endef

# 安装阶段将 Runner 的 cargo / rustc / rustdoc 软链接至 OpenWrt staging_dir/host/bin
define Host/Install
	$(INSTALL_DIR) $(STAGING_DIR)/host/bin
	ln -sfn "$(CI_RUST_ROOT)/bin/cargo" "$(STAGING_DIR)/host/bin/cargo"
	ln -sfn "$(CI_RUST_ROOT)/bin/rustc" "$(STAGING_DIR)/host/bin/rustc"
	ln -sfn "$(CI_RUST_ROOT)/bin/rustdoc" "$(STAGING_DIR)/host/bin/rustdoc"
endef

define Host/Uninstall
	rm -f $(addprefix $(STAGING_DIR)/host/bin/,cargo rustc rustdoc)
endef
