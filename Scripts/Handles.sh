#!/bin/bash
# ==============================================================================
# 脚本名称：Handles.sh
# 作用说明：在 feeds 安装与自定义包拉取完成后、make defconfig 之前执行源码级修补（当前目录：./wrt/）
# 涵盖内容：内核模块打包冲突修复、编译依赖修复、主题美化、LuCI 菜单归类与 Tailscale 内核参数保护
# ==============================================================================

FEEDS_PATH="./feeds"
PACKAGE_PATH="./package"

# 通用修补包装函数：FIX <修补项名称> <守卫文件或目录路径> <修补命令...>
# 当守卫路径存在时才执行修补；若个别修补失败仅打印提示，不中断整体固件编译流程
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

# 1. 修复上游 owrt 分支中 kmod-nft-bridge 与 kmod-nf-conntrack-bridge 重复打包 nf_conntrack_bridge.ko 的问题
# 背景：上游将 nf_conntrack_bridge.ko 拆分为独立的 kmod-nf-conntrack-bridge，但未同步移除 include/netfilter.mk 中 NFT_BRIDGE 的旧条目，
#       导致 IPK (opkg) 安装根文件系统时触发 check_data_file_clashes 文件归属冲突报错。
# 方案：移除 NFT_BRIDGE 中的重复模块条目，并让 kmod-nft-bridge 显式依赖 +kmod-nf-conntrack-bridge，兼顾无冲突打包与完整功能。
FIX_NFT_BRIDGE_CLASH() {
	local INC_NF_MK="./include/netfilter.mk"
	local PKG_NF_MK="./package/kernel/linux/modules/netfilter.mk"

	sed -i '/call nf_add,NFT_BRIDGE,CONFIG_NF_CONNTRACK_BRIDGE,/d' "$INC_NF_MK"
	sed -i '/^define KernelPackage\/nft-bridge$/,/^endef$/s/^[[:space:]]*DEPENDS:=+kmod-nft-core$/  DEPENDS:=+kmod-nft-core +kmod-nf-conntrack-bridge/' "$PKG_NF_MK"

	! grep -Fq "call nf_add,NFT_BRIDGE,CONFIG_NF_CONNTRACK_BRIDGE," "$INC_NF_MK" && \
		grep -A 6 "^define KernelPackage/nft-bridge$" "$PKG_NF_MK" | grep -Fq "+kmod-nf-conntrack-bridge"
}
if [ -f "./package/kernel/linux/modules/netfilter.mk" ] && grep -Fq "define KernelPackage/nf-conntrack-bridge" "./package/kernel/linux/modules/netfilter.mk"; then
	FIX "nft-bridge-clash" "./include/netfilter.mk" FIX_NFT_BRIDGE_CLASH
fi

# 2. 关闭 GnuTLS 的 TPM2 自动探测，避免宿主环境检测到 TSS2 库而引入未声明依赖导致编译失败
GNUTLS_FILE="$FEEDS_PATH/packages/libs/gnutls/Makefile"
if [ -f "$GNUTLS_FILE" ] && ! grep -Fq -- '--without-tpm2' "$GNUTLS_FILE"; then
	FIX "gnutls" "$GNUTLS_FILE" sed -i '/package.mk/a CONFIGURE_ARGS += --without-tpm2' "$GNUTLS_FILE"
fi

# 3. 保持 Argon 主题原生默认蓝紫色 (#5e72e4)，仅将默认登录背景图替换为自带的纯透明/空白背景
ARGON_BG_FILE=$(find "$PACKAGE_PATH" -type f -path "*/luci-theme-argon/htdocs/luci-static/argon/img/bg.webp" | head -1)
if [ -n "$ARGON_BG_FILE" ] && [ -f "$ARGON_BG_FILE" ]; then
	ARGON_DIR=$(dirname "$ARGON_BG_FILE")
	if [ -f "$ARGON_DIR/blank.png" ]; then
		FIX "theme-argon-bg" "$ARGON_BG_FILE" cp -f "$ARGON_DIR/blank.png" "$ARGON_BG_FILE"
	fi
fi

# 4. 将 WOL Ultra 从独立的“管控(control)”一级菜单移回“服务(services)”菜单下
# 目的：保持左侧一级导航栏整洁，固定为“状态 -> 系统 -> 服务 -> NAS -> VPN -> 网络 -> 退出”
WOLULTRA_MENU=$(find "$PACKAGE_PATH" -type f -path "*/luci-app-wolultra/root/usr/share/luci/menu.d/luci-app-wolultra.json" | head -1)
FIX_WOLULTRA_MENU() {
	jq 'del(."admin/control") | ."admin/services/wolultra" = ."admin/control/wolultra" | del(."admin/control/wolultra")' \
		"$WOLULTRA_MENU" > "${WOLULTRA_MENU}.tmp" && mv -f "${WOLULTRA_MENU}.tmp" "$WOLULTRA_MENU"
	jq -e 'has("admin/services/wolultra") and (has("admin/control") | not)' "$WOLULTRA_MENU" >/dev/null
}
if [ -n "$WOLULTRA_MENU" ]; then
	FIX "wolultra-menu" "$WOLULTRA_MENU" FIX_WOLULTRA_MENU
fi

# 5. 修改 natmapt 菜单位置：从“网络(network)”移至“服务(services)”（同步上游 VIKINGYFY 规范）
NATMAPT_FILE="$PACKAGE_PATH/luci-app-natmapt/root/usr/share/luci/menu.d/luci-app-natmap.json"
FIX "natmapt" "$NATMAPT_FILE" sed -i "s/network/services/g" "$NATMAPT_FILE"

# 6. 修复 Tailscale 与透明代理/科学上网共存的两项兼容性问题：
#   (1) 避免 Tailscale 启动时强行设置 net.ipv4.conf.all.src_valid_mark=1 导致局域网分流失效（tailscale#19860）
#   (2) 默认启用 disable_fw_config='1'（对应 LuCI“禁用防火墙配置”/--netfilter-mode=off），避免运营商大内网 CGNAT（100.64.0.0/10）下
#       Tailscale 的 ts-input 规则误拦截路由器本机经 HomeProxy / sing-box 透明代理重定向的流量
FIX_TAILSCALE_SRC_VALID_MARK() {
	local TS_INIT="$FEEDS_PATH/packages/net/tailscale/files/tailscale.init"
	local TS_CONF="$FEEDS_PATH/packages/net/tailscale/files/tailscale.conf"

	if [ -f "$TS_CONF" ]; then
		if ! grep -Fq "disable_src_valid_mark" "$TS_CONF"; then
			printf "\n\toption disable_src_valid_mark '1'\n" >> "$TS_CONF"
		fi
		if ! grep -Fq "disable_fw_config" "$TS_CONF"; then
			printf "\toption disable_fw_config '1'\n" >> "$TS_CONF"
		fi
	fi

	if [ -f "$TS_INIT" ] && ! grep -Fq "TS_DEBUG_DISABLE_SRC_VALID_MARK" "$TS_INIT"; then
		sed -i '/config_get fw_mode/a \  local disable_src_valid_mark\n  config_get_bool disable_src_valid_mark "settings" disable_src_valid_mark 1' "$TS_INIT"
		sed -i '/procd_append_param env TS_NO_LOGS_NO_SUPPORT=true/a \  [ "$disable_src_valid_mark" = "1" ] \&\& procd_append_param env TS_DEBUG_DISABLE_SRC_VALID_MARK=1' "$TS_INIT"
	fi
	sh -n "$TS_INIT"
}
FIX "tailscale-src-valid-mark" "$FEEDS_PATH/packages/net/tailscale/files/tailscale.init" FIX_TAILSCALE_SRC_VALID_MARK

# 7. 修复 LuCI DDNS 概览页面日志文本框无法纵向滚动查看的问题
DDNS_OVERVIEW_FILE=$(find "$PACKAGE_PATH" "$FEEDS_PATH/luci/" -type f -path "*/luci-app-ddns/htdocs/luci-static/resources/view/ddns/overview.js" 2>/dev/null | head -1)
if [ -n "$DDNS_OVERVIEW_FILE" ]; then
	FIX "ddns-log-scroll" "$DDNS_OVERVIEW_FILE" sed -i "s/'textarea', { 'style': 'width:100%;/'textarea', { 'style': 'width:100%; overflow-y:auto;/" "$DDNS_OVERVIEW_FILE"
fi

# 8. 将“重启(Reboot)”从“系统”子菜单提级至左侧一级主菜单，并排在“退出(order:999)”正上方(order:990)
# 同时为 Argon 主题侧栏补齐一级菜单项 Reboot 的图标样式，且标记 firstchild_ineligible 防止默认跳转至重启页
SYS_MENU_FILE="$FEEDS_PATH/luci/modules/luci-mod-system/root/usr/share/luci/menu.d/luci-mod-system.json"
FIX_REBOOT_MENU() {
	jq '."admin/reboot" = (."admin/system/reboot" + {"order": 990, "firstchild_ineligible": true}) | del(."admin/system/reboot")' \
		"$SYS_MENU_FILE" > "${SYS_MENU_FILE}.tmp" && mv -f "${SYS_MENU_FILE}.tmp" "$SYS_MENU_FILE"
	jq -e 'has("admin/reboot") and (has("admin/system/reboot") | not)' "$SYS_MENU_FILE" >/dev/null

	local ARGON_CSS
	ARGON_CSS=$(find "$PACKAGE_PATH" -type f -path "*/luci-theme-argon/htdocs/luci-static/argon/css/cascade.css" 2>/dev/null | head -1)
	if [ -n "$ARGON_CSS" ] && ! grep -Fq 'data-title="Reboot"' "$ARGON_CSS"; then
		cat << 'EOF' >> "$ARGON_CSS"

/* 一级主菜单“重启”项专属图标与醒目配色 */
.main .main-left .nav li a[data-title="Reboot"]::before,
.main .main-left .nav li .food[data-title="Reboot"]::before {
  content: "\e912";
  color: #f5365c;
}
EOF
	fi
}
FIX "reboot-top-menu" "$SYS_MENU_FILE" FIX_REBOOT_MENU

# 9. 将“系统 -> 终端 (ttyd)”默认设为不启动（option enable '0'），按需在网页勾选启用，提升安全性
TTYD_CONF="$FEEDS_PATH/packages/utils/ttyd/files/ttyd.config"
FIX_TTYD_DISABLE() {
	if ! grep -Eq "option[[:space:]]+enable" "$TTYD_CONF"; then
		sed -i "/^config ttyd/a \\\toption enable '0'" "$TTYD_CONF"
	else
		sed -i "s/option enable.*/option enable '0'/" "$TTYD_CONF"
	fi
	grep -Eq "option enable '0'" "$TTYD_CONF"
}
FIX "ttyd-default-disable" "$TTYD_CONF" FIX_TTYD_DISABLE

# 9.1 修复 ttyd 1.7.7 搭配 libwebsockets 5.1.0 启动绑定端口后立即退出的上游 Bug（openwrt/packages#31418 / tsl0922/ttyd#1589）
# 原理：libwebsockets 5.1 对外部 libuv 循环执行 lws_service() 仅跑一轮即返回，改为直接调用 uv_run(server->loop, UV_RUN_DEFAULT) 恢复阻塞监听
# 守卫：仅当 ttyd 版本为 1.7.7 且上游 patches 目录尚未包含 uv_run 修复补丁时才注入，避免未来上游合入修复后冲突
TTYD_PKG_DIR="$FEEDS_PATH/packages/utils/ttyd"
FIX_TTYD_LWS51() {
	local TTYD_MK="$TTYD_PKG_DIR/Makefile"
	local TTYD_PATCH_DIR="$TTYD_PKG_DIR/patches"
	local TTYD_PATCH="$TTYD_PATCH_DIR/101-fix-libwebsockets-5.1-event-loop.patch"

	grep -Fq "PKG_VERSION:=1.7.7" "$TTYD_MK" || return 0
	if [ -d "$TTYD_PATCH_DIR" ] && grep -Rqs "uv_run(server->loop, UV_RUN_DEFAULT)" "$TTYD_PATCH_DIR"; then
		return 0
	fi

	mkdir -p "$TTYD_PATCH_DIR"
	cat << 'EOF' > "$TTYD_PATCH"
--- a/src/server.c
+++ b/src/server.c
@@ -610,7 +610,7 @@ int main(int argc, char **argv) {
     uv_signal_start(&signals[i], signal_cb, sig_nums[i]);
   }
 
-  lws_service(context, 0);
+  uv_run(server->loop, UV_RUN_DEFAULT);
 
   for (int i = 0; i < sig_count; i++) {
     uv_signal_stop(&signals[i]);
EOF
	[ -s "$TTYD_PATCH" ]
}
FIX "ttyd-lws-5.1-loop" "$TTYD_PKG_DIR/Makefile" FIX_TTYD_LWS51

# 10. 优化 HomeProxy“服务状态”页连通性测试：
#   (1) 精简测试列表，仅保留“百度”和“Google”两项
#   (2) 为后端检测命令 curl 强制加上 -4，避免开启 IPv6 支持（供本机 DDNS 使用）但代理节点仅支持 IPv4 出口时页面误报失败
HP_STATUS_JS=$(find "$PACKAGE_PATH" -type f -path "*/luci-app-homeproxy/htdocs/luci-static/resources/view/homeproxy/status.js" 2>/dev/null | head -1)
HP_RPCD_UC=$(find "$PACKAGE_PATH" -type f -path "*/luci-app-homeproxy/root/usr/share/rpcd/ucode/luci.homeproxy" 2>/dev/null | head -1)
FIX_HOMEPROXY_TEST_SITES() {
	sed -i "/type: 'bilibili'/d; /type: 'jd'/d; /type: 'github'/d; /type: 'youtube'/d" "$HP_STATUS_JS"
	if [ -n "$HP_RPCD_UC" ] && [ -f "$HP_RPCD_UC" ]; then
		sed -i 's|/usr/bin/curl --location|/usr/bin/curl -4 --location|g' "$HP_RPCD_UC"
		grep -Fq '/usr/bin/curl -4 --location' "$HP_RPCD_UC"
	fi
	grep -Fq "type: 'baidu'" "$HP_STATUS_JS" && grep -Fq "type: 'google'" "$HP_STATUS_JS" && ! grep -Fq "type: 'bilibili'" "$HP_STATUS_JS"
}
if [ -n "$HP_STATUS_JS" ]; then
	FIX "homeproxy-test-sites" "$HP_STATUS_JS" FIX_HOMEPROXY_TEST_SITES
fi

# 11. 默认取消勾选 DNS“重绑定保护”(rebind_protection=0)，避免解析企业/内网私网 IP 域名时被丢弃
DHCP_CONF="./package/network/services/dnsmasq/files/dhcp.conf"
FIX "dns-rebind-off" "$DHCP_CONF" sed -i "s/option rebind_protection[[:space:]]\+1/option rebind_protection 0/" "$DHCP_CONF"

# 12. 将“网络 -> 网络诊断”中的默认测试地址（Ping / 路由追踪 / DNS 查询）统一改为 www.baidu.com
# 说明：diagnostics.js 会优先读取 UCI 配置 luci.diag.{dns,ping,route}，而该配置由 50_luci-mod-admin-full 在首次开机从 /etc/os-release 写入，
#       因此需同时修补 uci-defaults 初始化脚本与前端兜底值
DIAG_JS="$FEEDS_PATH/luci/modules/luci-mod-network/htdocs/luci-static/resources/view/network/diagnostics.js"
DIAG_UCI_DEF="$FEEDS_PATH/luci/modules/luci-mod-network/root/etc/uci-defaults/50_luci-mod-admin-full"
FIX_NETWORK_DIAG_BAIDU() {
	sed -i "s/'openwrt\.org'/'www.baidu.com'/g" "$DIAG_JS"
	if [ -f "$DIAG_UCI_DEF" ]; then
		sed -i "s/\${host:-openwrt\.org}/www.baidu.com/g" "$DIAG_UCI_DEF"
		grep -Fq "set luci.diag.ping='www.baidu.com'" "$DIAG_UCI_DEF"
	fi
	grep -Fq "'www.baidu.com'" "$DIAG_JS"
}
FIX "network-diag-baidu" "$DIAG_JS" FIX_NETWORK_DIAG_BAIDU

# 13. 默认启用 UPnP IGD & PCP/NAT-PMP 服务，并将通告上下行速率置 0（自动读取真实 WAN 速率），一套配置通吃公网与大内网拨号
UPNP_CONF=$(find "$PACKAGE_PATH" "$FEEDS_PATH/packages/" -type f -path "*/miniupnpd/files/upnpd.config" 2>/dev/null | head -1)
FIX_UPNP_DEFAULTS() {
	sed -i \
		-e 's/option enabled[[:space:]]\+0/option enabled\t\t1/' \
		-e 's/option download[[:space:]]\+[0-9]\+/option download\t\t0/' \
		-e 's/option upload[[:space:]]\+[0-9]\+/option upload\t\t0/' \
		"$UPNP_CONF"
	grep -Eq 'option enabled[[:space:]]+1' "$UPNP_CONF" && grep -Eq 'option download[[:space:]]+0' "$UPNP_CONF"
}
if [ -n "$UPNP_CONF" ]; then
	FIX "upnp-defaults" "$UPNP_CONF" FIX_UPNP_DEFAULTS
fi

# 14. 优化 frpc 菜单中英文名称：英文界面显示“frp Client”，中文界面显示“frp客户端”
FRPC_MENU="$FEEDS_PATH/luci/applications/luci-app-frpc/root/usr/share/luci/menu.d/luci-app-frpc.json"
FRPC_PO="$FEEDS_PATH/luci/applications/luci-app-frpc/po/zh_Hans/frpc.po"
FIX_FRPC_MENU_NAME() {
	jq '."admin/services/frp".title = "frp Client"' "$FRPC_MENU" > "${FRPC_MENU}.tmp" && mv -f "${FRPC_MENU}.tmp" "$FRPC_MENU"
	jq -e '."admin/services/frp".title == "frp Client"' "$FRPC_MENU" >/dev/null
	if [ -f "$FRPC_PO" ] && ! grep -Fq 'msgid "frp Client"' "$FRPC_PO"; then
		printf '\nmsgid "frp Client"\nmsgstr "frp客户端"\n' >> "$FRPC_PO"
	fi
}
FIX "frpc-menu-name" "$FRPC_MENU" FIX_FRPC_MENU_NAME

# 15. 将 WOL Ultra 菜单的中文翻译由“超级网络唤醒”改为“网络唤醒”（英文 WOL Ultra 保持不变）
WOLULTRA_PO=$(find "$PACKAGE_PATH" -type f -path "*/luci-app-wolultra/po/zh_Hans/wolultra.po" 2>/dev/null | head -1)
if [ -n "$WOLULTRA_PO" ]; then
	FIX "wolultra-zh-name" "$WOLULTRA_PO" sed -i 's/msgstr "超级网络唤醒"/msgstr "网络唤醒"/g' "$WOLULTRA_PO"
fi
