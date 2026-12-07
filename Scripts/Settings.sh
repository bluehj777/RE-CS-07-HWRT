#!/bin/bash
# ==============================================================================
# 脚本名称：Settings.sh
# 作用说明：定制固件默认参数（IP/主机名/主题/签名/无线/包格式）与注入自建软件源（当前目录：./wrt/）
# 运行机制：分为两个阶段调用：
#   - 阶段一（默认无参，make defconfig 前运行）：修改默认配置、裁剪无无线机型预留内存、写入 Kconfig 选项
#   - 阶段二（--post-defconfig，make defconfig 后运行）：读取精确包架构名，动态生成 IPK/APK 自建源配置并内置 set-mirror 工具
# ==============================================================================

# =========================================================
# 阶段二（--post-defconfig）：在 make defconfig 后提取精确架构并注入自建镜像源
# =========================================================
if [[ "${1:-}" == "--post-defconfig" ]]; then
	# 通过 OpenWrt 顶层 rules.mk 读取当前设备最终解析出的软件包架构名（例如 aarch64_cortex-a53）
	WRT_ARCH=$(make --no-print-directory -s -f - TOPDIR="$PWD" ci-arch <<'MAKE'
include $(TOPDIR)/rules.mk
.PHONY: ci-arch
ci-arch:
	@printf '%s\n' '$(ARCH_PACKAGES)'
MAKE
)
	echo "Detected ARCH_PACKAGES: $WRT_ARCH"
	if [ -n "${GITHUB_ENV:-}" ]; then
		echo "WRT_ARCH=$WRT_ARCH" >> "$GITHUB_ENV"
	fi

	DEFAULT_CN_FILE="./package/emortal/default-settings/files/99-default-settings-chinese"
	if [ -f "$DEFAULT_CN_FILE" ]; then
		# 保留上游脚本前半部分的时区 (Asia/Shanghai) 与国内 NTP 服务器设置，截断移除原有的官方镜像源改写段
		awk '
			/^if uci -q get system\.@imm_init\[0\]\.opkg_mirror/ { exit }
			/^sed -i\.bak .*distfeeds/ { exit }
			/^exit 0/ { exit }
			{ print }
		' "$DEFAULT_CN_FILE" > "${DEFAULT_CN_FILE}.tmp"
		mv -f "${DEFAULT_CN_FILE}.tmp" "$DEFAULT_CN_FILE"

		# 收集当前配置实际启用的软件源分类（base/luci/packages 默认启用，routing/telephony 按需启用）
		ENABLED_FEEDS=("base" "luci" "packages")
		grep -q "^CONFIG_FEED_routing=y" ./.config && ENABLED_FEEDS+=("routing")
		grep -q "^CONFIG_FEED_telephony=y" ./.config && ENABLED_FEEDS+=("telephony")

		MIRROR_BASE="${WRT_MIRROR_URL%/}"
		MIRROR_SUBDIR="${WRT_MIRROR_DIR:-re-cs-07}"

		# 按当前固件包管理格式（APK 或 IPK）写入对应的自建源地址（公开仓库默认写入占位域名防隐私泄露）
		if [ -n "$MIRROR_BASE" ]; then
			if [[ "${WRT_FMT^^}" == "APK" ]]; then
				{
					echo 'mkdir -p /etc/apk/repositories.d'
					echo 'cat << "EOF" > /etc/apk/repositories.d/distfeeds.list'
					echo "${MIRROR_BASE}/targets/${WRT_TARGET}/${WRT_SUBTARGET}/packages-apk/packages.adb"
					for FEED in "${ENABLED_FEEDS[@]}"; do
						echo "${MIRROR_BASE}/packages/${WRT_ARCH}/${MIRROR_SUBDIR}/apk/${FEED}/packages.adb"
					done
					echo 'EOF'
					# 为 APK 固件补充官方稳定版 packages-25.12 补充源（base / luci / packages，不挂 kmods，ABI 与 OpenSSL 3.5 一致，随时补装冷门小工具；切勿执行 apk upgrade）
					echo 'cat << "EOF" > /etc/apk/repositories.d/customfeeds.list'
					echo '# ImmortalWrt 25.12 官方国内镜像补充源（base / luci / packages，不含内核模块；已内置官方公钥可直接 apk add，切勿执行 apk upgrade）'
					echo "https://mirrors.vsean.net/openwrt/releases/packages-25.12/${WRT_ARCH}/base/packages.adb"
					echo "https://mirrors.vsean.net/openwrt/releases/packages-25.12/${WRT_ARCH}/luci/packages.adb"
					echo "https://mirrors.vsean.net/openwrt/releases/packages-25.12/${WRT_ARCH}/packages/packages.adb"
					echo 'EOF'
					# 内置 ImmortalWrt 25.12 官方 APK 公钥，避免官方补充源报 UNTRUSTED signature 警告
					echo 'mkdir -p /etc/apk/keys'
					echo 'cat << "EOF" > /etc/apk/keys/immortalwrt-25.12.pem'
					echo '-----BEGIN PUBLIC KEY-----'
					echo 'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEHWuRPmchzSKwenEyU7Og06A7Fi5s'
					echo 'kJ2yc3B/0+CboE4Gd2DLuJGdq2E7qX8fqyb2+EJgwmBUadshKA0hET7EjA=='
					echo '-----END PUBLIC KEY-----'
					echo 'EOF'
				} >> "$DEFAULT_CN_FILE"
				echo "Injected custom APK mirror feeds ($MIRROR_BASE -> $MIRROR_SUBDIR/apk + official 25.12 base/luci/packages + immortalwrt-25.12.pem) into 99-default-settings-chinese!"
			else
				{
					echo 'mkdir -p /etc/opkg'
					echo 'cat << "EOF" > /etc/opkg/distfeeds.conf'
					echo "src/gz immortalwrt_kmods ${MIRROR_BASE}/targets/${WRT_TARGET}/${WRT_SUBTARGET}/packages"
					for FEED in "${ENABLED_FEEDS[@]}"; do
						echo "src/gz immortalwrt_${FEED} ${MIRROR_BASE}/packages/${WRT_ARCH}/${MIRROR_SUBDIR}/${FEED}"
					done
					echo 'EOF'
					# 为 IPK 固件在 customfeeds.conf 中以注释形式预留官方 24.10 补充源备忘（base / luci / packages，避免跨版本误升级 OpenSSL 3.5 底层库）
					echo 'if [ -f /etc/opkg/customfeeds.conf ] && ! grep -Fq "immortalwrt_2410_packages" /etc/opkg/customfeeds.conf; then'
					echo '	cat << "EOF" >> /etc/opkg/customfeeds.conf'
					echo '# 备选：ImmortalWrt 24.10 官方国内镜像补充源（base / luci / packages；取消注释可临时装小工具，切勿用于升级系统底层库）'
					echo "# src/gz immortalwrt_2410_base https://mirrors.vsean.net/openwrt/releases/packages-24.10/${WRT_ARCH}/base"
					echo "# src/gz immortalwrt_2410_luci https://mirrors.vsean.net/openwrt/releases/packages-24.10/${WRT_ARCH}/luci"
					echo "# src/gz immortalwrt_2410_packages https://mirrors.vsean.net/openwrt/releases/packages-24.10/${WRT_ARCH}/packages"
					echo 'EOF'
					echo 'fi'
					echo "sed -i 's/^option check_signature/#option check_signature/' /etc/opkg.conf 2>/dev/null || true"
				} >> "$DEFAULT_CN_FILE"
				echo "Injected custom IPK mirror feeds ($MIRROR_BASE -> $MIRROR_SUBDIR + commented 24.10 base/luci/packages fallback) into 99-default-settings-chinese!"
			fi
		elif [[ "${WRT_FMT^^}" != "APK" ]] && [ -f "$GITHUB_WORKSPACE/Scripts/patches/99-default-settings-chinese" ]; then
			# 兜底逻辑：当未传入 WRT_MIRROR_URL 且为 IPK 模式时，追加静态补丁模板
			cat "$GITHUB_WORKSPACE/Scripts/patches/99-default-settings-chinese" >> "$DEFAULT_CN_FILE"
		fi

		echo "exit 0" >> "$DEFAULT_CN_FILE"
		chmod +x "$DEFAULT_CN_FILE"
	fi

	# 向固件内置 /usr/bin/set-mirror 快捷命令：刷机后通过 SSH 执行 `set-mirror 真实域名` 即可一键替换占位软件源（兼容 IPK 与 APK）
	SET_MIRROR_BIN="./package/base-files/files/usr/bin/set-mirror"
	mkdir -p "$(dirname "$SET_MIRROR_BIN")"
	cat << EOF > "$SET_MIRROR_BIN"
#!/bin/sh
# 固件内置自建软件源域名一键替换工具（自动兼容 opkg 与 apk）

INPUT="\${1%/}"
if [ -z "\$INPUT" ]; then
	echo "用法: set-mirror <域名 或 完整镜像根URL>"
	echo "示例1 (仅填域名): set-mirror mirror.example.com"
	echo "示例2 (完整地址): set-mirror https://mirror.example.com/mirror/open/Immortalwrt/snapshots"
	exit 1
fi

# 自动补全协议头与默认目录前缀
case "\$INPUT" in
	http://*|https://*)
		REST="\${INPUT#*://}"
		if [ "\$REST" = "\${REST#*/}" ]; then
			NEW_BASE="\${INPUT}/mirror/open/Immortalwrt/snapshots"
		else
			NEW_BASE="\$INPUT"
		fi
		;;
	*)
		NEW_BASE="https://\${INPUT}/mirror/open/Immortalwrt/snapshots"
		;;
esac

UPDATED=0
for FILE in /etc/opkg/distfeeds.conf /etc/apk/repositories.d/distfeeds.list; do
	if [ -f "\$FILE" ]; then
		sed -i "s|https\?://[^[:space:]]*/targets/${WRT_TARGET}/|\${NEW_BASE}/targets/${WRT_TARGET}/|g; s|https\?://[^[:space:]]*/packages/${WRT_ARCH}/|\${NEW_BASE}/packages/${WRT_ARCH}/|g" "\$FILE"
		echo "已更新软件源配置文件: \$FILE"
		cat "\$FILE"
		UPDATED=1
	fi
done

if [ "\$UPDATED" -eq 0 ]; then
	echo "未找到可更新的软件源配置文件。"
	exit 1
fi

echo "软件源域名替换完成！现在可执行 opkg update (或 apk update) 刷新软件列表。"
EOF
	chmod 0755 "$SET_MIRROR_BIN"
	echo "Installed /usr/bin/set-mirror helper script!"
	exit 0
fi

# =========================================================
# 阶段一（默认）：常规系统定制与 Kconfig 预写入
# =========================================================

# 移除默认 LuCI 集合中的在线升级插件 luci-app-attendedsysupgrade
find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "/attendedsysupgrade/d" {} +
#修改默认主题
find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "s/luci-theme-bootstrap/luci-theme-$WRT_THEME/g" {} +
#修改immortalwrt.lan关联IP
find ./feeds/luci/modules/luci-mod-system/ -type f -name "flash.js" -exec sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" {} +

#添加系统状态页编译日期与作者标识
WRT_DATE_SHORT=$(echo "$WRT_DATE" | sed 's/\([0-9][0-9]\)\.\([0-9][0-9]\)\.\([0-9][0-9]\)-.*/20\1.\2.\3/')
find ./feeds/luci/modules/luci-mod-status/ -type f -name "10_system.js" -exec sed -i "s/(\(luciversion || ''\))/(\1) + (' \/ Build by bluehj $WRT_DATE_SHORT')/g" {} +

# 精简 Argon 25.12 主题页脚（ucode .ut 模板）：
# - 登录页底部 (footer_login.ut)：仅显示清爽编译日期（不含 Lua 提示）
# - 登录后右下角 (footer.ut)：显示编译日期并保留原版“Lua 兼容模式激活”提示
ARGON_LOGIN_FOOTER=$(find ./package/ -path "*/luci-theme-argon/*" -name "footer_login.ut" -type f 2>/dev/null | head -1)
if [ -n "$ARGON_LOGIN_FOOTER" ]; then
	sed -i '/Powered by/,/{% endif %}/c\\t\tPowered by ImmortalWrt \/ Build by bluehj '"$WRT_DATE_SHORT" "$ARGON_LOGIN_FOOTER"
	echo "Argon login footer has been simplified!"
fi
ARGON_MAIN_FOOTER=$(find ./package/ -path "*/luci-theme-argon/*" -name "footer.ut" -type f 2>/dev/null | head -1)
if [ -n "$ARGON_MAIN_FOOTER" ]; then
	sed -i '/Powered by/,/{{ version\.distrevision }})<\/a>/c\\t\t\t\tPowered by ImmortalWrt \/ Build by bluehj '"$WRT_DATE_SHORT" "$ARGON_MAIN_FOOTER"
	echo "Argon main footer has been simplified (keeping Lua compatibility indicator)!"
fi

#带WIFI机型的默认SSID与密码设置（无WIFI机型自动跳过，方便作为其他机型模板复用）
if [[ "${WRT_WIFI:-}" != "WIFI-NO" ]] && [ -n "${WRT_SSID:-}" ]; then
	WIFI_UC="./package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
	ROUTER_TOOL="./package/emortal/luci-app-router-tool/root/etc/config/router-tool"
	for file in "$ROUTER_TOOL" "$WIFI_UC"; do
		[ -f "$file" ] && sed -i "s/ssid '.*'/ssid '$WRT_SSID'/g; s/key '.*'/key '$WRT_WORD'/g; s/ssid='.*'/ssid='$WRT_SSID'/g; s/key='.*'/key='$WRT_WORD'/g" "$file"
	done
fi

CFG_FILE="./package/base-files/files/bin/config_generate"
#修改默认IP地址
sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" "$CFG_FILE"
#修改默认主机名
sed -i "s/hostname='.*'/hostname='$WRT_NAME'/g" "$CFG_FILE"

#基础LuCI与中文语言配置
echo "CONFIG_PACKAGE_luci=y" >> ./.config
echo "CONFIG_LUCI_LANG_zh_Hans=y" >> ./.config
echo "CONFIG_PACKAGE_luci-theme-$WRT_THEME=y" >> ./.config

#引入私有扩展配置（与上游 VIKINGYFY 保持一致）
if [ -f "$GITHUB_WORKSPACE/Config/PRIVATE.txt" ]; then
	echo "Applying private configurations from PRIVATE.txt..."
	cat "$GITHUB_WORKSPACE/Config/PRIVATE.txt" >> ./.config
fi

#手动调整的插件
if [ -n "${WRT_PACKAGE:-}" ]; then
	echo -e "$WRT_PACKAGE" >> ./.config
fi

#精简 advancedplus 无用菜单项
ADV_LUA=$(find ./package/ -path "*/luci-app-advancedplus/luasrc/controller/advancedplus.lua" -type f 2>/dev/null | head -1)
if [ -n "$ADV_LUA" ]; then
	sed -i '/advancedplus\/advancedset/d; /advancedplus\/advancedipk/d' "$ADV_LUA"
fi
ADV_INIT=$(find ./package/ -path "*/luci-app-advancedplus/root/etc/*" -name "advancedplus" -type f 2>/dev/null | head -1)
if [ -n "$ADV_INIT" ]; then
	sed -i '/^start() {/,/^}$/ { /advancedset/s/^\(.*advancedset.*\)$/#\1/ }' "$ADV_INIT"
fi

#高通平台无WIFI机型调整Q6预留内存大小（适配最新 owrt 分支 dts 路径）
DTS_PATH="./target/linux/qualcommax/dts/"
if [[ "${WRT_TARGET^^}" == *"QUALCOMMAX"* ]]; then
	if [[ "${WRT_WIFI:-}" == "WIFI-NO" ]] || [[ "${WRT_CONFIG,,}" == *"wifi"* && "${WRT_CONFIG,,}" == *"no"* ]]; then
		find "$DTS_PATH" -type f ! -iname '*nowifi*' -exec sed -i 's/ipq\(6018\|8074\).dtsi/ipq\1-nowifi.dtsi/g' {} +
		echo "qualcommax set up nowifi successfully!"
	fi
fi

#IPK / APK 包管理器格式切换
echo "CONFIG_PACKAGE_default-settings-chn=y" >> ./.config
if [[ "${WRT_FMT^^}" == "APK" ]]; then
	echo "CONFIG_USE_APK=y" >> ./.config
	echo "APK package management has been enabled!"
else
	echo "CONFIG_USE_APK=n" >> ./.config
	echo "IPK package management has been enabled!"
fi

# 定制 uHTTPd 默认参数：开启 HTTP(80)+HTTPS(443) 双栈监听但不强制跳转、取消私网过滤、采用 RSA 2048 位自签名证书
uhttpd_config_file="./package/network/services/uhttpd/files/uhttpd.config"
if [ -f "$uhttpd_config_file" ]; then
	sed -i \
		-e 's/^[[:space:]]*#[[:space:]]*list listen_https[[:space:]]\+0\.0\.0\.0:443/\tlist listen_https\t0.0.0.0:443/' \
		-e 's/^[[:space:]]*#[[:space:]]*list listen_https[[:space:]]\+\[::\]:443/\tlist listen_https\t[::]:443/' \
		-e 's/option rfc1918_filter[[:space:]]\+1/option rfc1918_filter 0/' \
		-e 's/option key_type[[:space:]]\+ec/option key_type\t\trsa/' \
		-e 's/option bits[[:space:]]\+256/option bits\t\t2048/' \
		"$uhttpd_config_file"
	echo "uHTTPd defaults updated: HTTPS 443 enabled (non-forced), rfc1918_filter=0, RSA 2048 bits!"
fi
