#!/bin/bash

#当前工作目录：./wrt/
FEEDS_PATH="./feeds"
PACKAGE_PATH="./package"

#修补命令统一入口：FIX <名称> <守卫路径> <命令...>
FIX() {
	local NAME=$1
	local GUARD=$2
	shift 2

	[ -d "$GUARD" ] || [ -f "$GUARD" ] || return 0

	echo " "
	if "$@"; then
		echo "$NAME has been fixed!"
	else
		echo "$NAME fix failed; continuing!"
	fi
}

#关闭GnuTLS的TPM2自动探测，避免引入未声明的TSS2依赖导致编译失败
GNUTLS_FILE="$FEEDS_PATH/packages/libs/gnutls/Makefile"
if [ -f "$GNUTLS_FILE" ] && ! grep -Fq -- '--without-tpm2' "$GNUTLS_FILE"; then
	FIX "gnutls" "$GNUTLS_FILE" sed -i '/package.mk/a CONFIGURE_ARGS += --without-tpm2' "$GNUTLS_FILE"
fi

#保持Argon原生默认蓝紫色(#5e72e4)，仅将登录背景替换为空白背景
ARGON_BG_FILE=$(find "$PACKAGE_PATH" -type f -path "*/luci-theme-argon/htdocs/luci-static/argon/img/bg.webp" | head -1)
if [ -n "$ARGON_BG_FILE" ] && [ -f "$ARGON_BG_FILE" ]; then
	ARGON_DIR=$(dirname "$ARGON_BG_FILE")
	if [ -f "$ARGON_DIR/blank.png" ]; then
		FIX "theme-argon-bg" "$ARGON_BG_FILE" cp -f "$ARGON_DIR/blank.png" "$ARGON_BG_FILE"
	fi
fi

#将 WOL Ultra 从独立“管控(control)”一级菜单移回“服务(services)”菜单下，保持左侧菜单简洁一致
WOLULTRA_MENU=$(find "$PACKAGE_PATH" -type f -path "*/luci-app-wolultra/root/usr/share/luci/menu.d/luci-app-wolultra.json" | head -1)
FIX_WOLULTRA_MENU() {
	jq 'del(."admin/control") | ."admin/services/wolultra" = ."admin/control/wolultra" | del(."admin/control/wolultra")' \
		"$WOLULTRA_MENU" > "${WOLULTRA_MENU}.tmp" && mv -f "${WOLULTRA_MENU}.tmp" "$WOLULTRA_MENU"
	jq -e 'has("admin/services/wolultra") and (has("admin/control") | not)' "$WOLULTRA_MENU" >/dev/null
}
if [ -n "$WOLULTRA_MENU" ]; then
	FIX "wolultra-menu" "$WOLULTRA_MENU" FIX_WOLULTRA_MENU
fi

#修改natmapt菜单位置至“服务”（同步上游 VIKINGYFY）
NATMAPT_FILE="$PACKAGE_PATH/luci-app-natmapt/root/usr/share/luci/menu.d/luci-app-natmap.json"
FIX "natmapt" "$NATMAPT_FILE" sed -i "s/network/services/g" "$NATMAPT_FILE"

#修复Tailscale启动时强制改写 net.ipv4.conf.all.src_valid_mark=1 导致局域网分流/科学上网异常的问题（tailscale#19860）
FIX_TAILSCALE_SRC_VALID_MARK() {
	local TS_INIT="$FEEDS_PATH/packages/net/tailscale/files/tailscale.init"
	local TS_CONF="$FEEDS_PATH/packages/net/tailscale/files/tailscale.conf"

	if [ -f "$TS_CONF" ] && ! grep -Fq "disable_src_valid_mark" "$TS_CONF"; then
		printf "\n\toption disable_src_valid_mark '1'\n" >> "$TS_CONF"
	fi

	if [ -f "$TS_INIT" ] && ! grep -Fq "TS_DEBUG_DISABLE_SRC_VALID_MARK" "$TS_INIT"; then
		sed -i '/config_get fw_mode/a \  local disable_src_valid_mark\n  config_get_bool disable_src_valid_mark "settings" disable_src_valid_mark 1' "$TS_INIT"
		sed -i '/procd_append_param env TS_NO_LOGS_NO_SUPPORT=true/a \  [ "$disable_src_valid_mark" = "1" ] \&\& procd_append_param env TS_DEBUG_DISABLE_SRC_VALID_MARK=1' "$TS_INIT"
	fi
	sh -n "$TS_INIT"
}
FIX "tailscale-src-valid-mark" "$FEEDS_PATH/packages/net/tailscale/files/tailscale.init" FIX_TAILSCALE_SRC_VALID_MARK

#修复DDNS日志框无法纵向滚动问题
DDNS_OVERVIEW_FILE=$(find "$PACKAGE_PATH" "$FEEDS_PATH/luci/" -type f -path "*/luci-app-ddns/htdocs/luci-static/resources/view/ddns/overview.js" 2>/dev/null | head -1)
if [ -n "$DDNS_OVERVIEW_FILE" ]; then
	FIX "ddns-log-scroll" "$DDNS_OVERVIEW_FILE" sed -i "s/'textarea', { 'style': 'width:100%;/'textarea', { 'style': 'width:100%; overflow-y:auto;/" "$DDNS_OVERVIEW_FILE"
fi
