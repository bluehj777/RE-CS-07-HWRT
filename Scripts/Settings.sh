#!/bin/bash

# =========================================================
# 阶段二（--post-defconfig）：在 make defconfig 后提取精确架构并注入自建镜像源
# =========================================================
if [[ "${1:-}" == "--post-defconfig" ]]; then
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
		# 保留上游脚本前半部分的时区(Asia/Shanghai)与国内NTP设置，移除原有的镜像源改写段
		awk '
			/^if uci -q get system\.@imm_init\[0\]\.opkg_mirror/ { exit }
			/^sed -i\.bak .*distfeeds/ { exit }
			/^exit 0/ { exit }
			{ print }
		' "$DEFAULT_CN_FILE" > "${DEFAULT_CN_FILE}.tmp"
		mv -f "${DEFAULT_CN_FILE}.tmp" "$DEFAULT_CN_FILE"

		# 收集当前配置实际启用的软件源分类（base/luci/packages 默认启用，routing/telephony 按需）
		ENABLED_FEEDS=("base" "luci" "packages")
		grep -q "^CONFIG_FEED_routing=y" ./.config && ENABLED_FEEDS+=("routing")
		grep -q "^CONFIG_FEED_telephony=y" ./.config && ENABLED_FEEDS+=("telephony")

		MIRROR_BASE="${WRT_MIRROR_URL%/}"
		MIRROR_SUBDIR="${WRT_MIRROR_DIR:-re-cs-07}"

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
				} >> "$DEFAULT_CN_FILE"
				echo "Injected custom APK mirror feeds ($MIRROR_BASE -> $MIRROR_SUBDIR/apk) into 99-default-settings-chinese!"
			else
				{
					echo 'mkdir -p /etc/opkg'
					echo 'cat << "EOF" > /etc/opkg/distfeeds.conf'
					echo "src/gz immortalwrt_kmods ${MIRROR_BASE}/targets/${WRT_TARGET}/${WRT_SUBTARGET}/packages"
					for FEED in "${ENABLED_FEEDS[@]}"; do
						echo "src/gz immortalwrt_${FEED} ${MIRROR_BASE}/packages/${WRT_ARCH}/${MIRROR_SUBDIR}/${FEED}"
					done
					echo 'EOF'
					echo "sed -i 's/^option check_signature/#option check_signature/' /etc/opkg.conf 2>/dev/null || true"
				} >> "$DEFAULT_CN_FILE"
				echo "Injected custom IPK mirror feeds ($MIRROR_BASE -> $MIRROR_SUBDIR) into 99-default-settings-chinese!"
			fi
		elif [[ "${WRT_FMT^^}" != "APK" ]] && [ -f "$GITHUB_WORKSPACE/Scripts/patches/99-default-settings-chinese" ]; then
			cat "$GITHUB_WORKSPACE/Scripts/patches/99-default-settings-chinese" >> "$DEFAULT_CN_FILE"
		fi

		echo "exit 0" >> "$DEFAULT_CN_FILE"
		chmod +x "$DEFAULT_CN_FILE"
	fi

	# 内置 set-mirror 快捷命令：刷机后执行 `set-mirror 真实域名` 即可一键替换软件源域名（兼容 IPK 与 APK）
	SET_MIRROR_BIN="./package/base-files/files/usr/bin/set-mirror"
	mkdir -p "$(dirname "$SET_MIRROR_BIN")"
	cat << EOF > "$SET_MIRROR_BIN"
#!/bin/sh

INPUT="\${1%/}"
if [ -z "\$INPUT" ]; then
	echo "用法: set-mirror <域名 或 完整镜像根URL>"
	echo "示例1 (仅填域名): set-mirror mirror.example.com"
	echo "示例2 (完整地址): set-mirror https://mirror.example.com/mirror/open/Immortalwrt/snapshots"
	exit 1
fi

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

#移除默认集合中的 luci-app-attendedsysupgrade
find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "/attendedsysupgrade/d" {} +
#修改默认主题
find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "s/luci-theme-bootstrap/luci-theme-$WRT_THEME/g" {} +
#修改immortalwrt.lan关联IP
find ./feeds/luci/modules/luci-mod-system/ -type f -name "flash.js" -exec sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" {} +

#添加系统状态页编译日期与作者标识
WRT_DATE_SHORT=$(echo "$WRT_DATE" | sed 's/\([0-9][0-9]\)\.\([0-9][0-9]\)\.\([0-9][0-9]\)-.*/20\1.\2.\3/')
find ./feeds/luci/modules/luci-mod-status/ -type f -name "10_system.js" -exec sed -i "s/(\(luciversion || ''\))/(\1) + (' \/ Build by bluehj $WRT_DATE_SHORT')/g" {} +

#修改Argon主题页脚署名
ARGON_HTM_FILES=$(find ./package/ -path "*/luci-theme-argon/*" -name "*.htm" -type f 2>/dev/null)
if [ -n "$ARGON_HTM_FILES" ]; then
	for HTM_FILE in $ARGON_HTM_FILES; do
		sed -i '/<a class="luci-link".*Powered by.*<\/a>/,/<%= ver\.distversion %>/c\\t\tPowered by ImmortalWrt / Build by bluehj '"$WRT_DATE_SHORT" "$HTM_FILE" 2>/dev/null
	done
	echo "Argon theme footer has been modified!"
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

#修改 uhttpd 默认证书密钥长度为 1024 bits
uhttpd_config_file="./package/network/services/uhttpd/files/uhttpd.config"
if [ -f "$uhttpd_config_file" ]; then
	sed -i 's/option bits\t\t256/option bits\t\t1024/' "$uhttpd_config_file"
	if grep -q "option bits.*1024" "$uhttpd_config_file"; then
		echo "The length of the uhttpd key has been successfully changed to 1024 bits"
	fi
fi
