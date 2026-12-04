#!/bin/bash

#安装和更新软件包（当前工作目录：./wrt/）
UPDATE_PACKAGE() {
	local PKG_NAME=$1
	local PKG_REPO=$2
	local PKG_BRANCH=$3
	local PKG_SPECIAL=$4
	local PKG_LIST=("$PKG_NAME" $5)  # 第5个参数为自定义名称列表
	local REPO_NAME=${PKG_REPO#*/}
	local REPO_PATH="./package/$REPO_NAME"

	echo " "

	# 删除本地 feeds 中可能存在的同名或关联软件包
	for NAME in "${PKG_LIST[@]}"; do
		echo "Search directory: $NAME"
		local FOUND_DIRS=$(find ./feeds/luci/ ./feeds/packages/ -maxdepth 3 -type d -iname "*$NAME*" 2>/dev/null)

		if [ -n "$FOUND_DIRS" ]; then
			while read -r DIR; do
				rm -rf "$DIR"
				echo "Delete directory: $DIR"
			done <<< "$FOUND_DIRS"
		else
			echo "Not found directory: $NAME"
		fi
	done

	if [[ "$PKG_SPECIAL" == "pkg" ]]; then
		REPO_PATH="./package/_tmp_$REPO_NAME"
	fi

	# 克隆 GitHub 仓库（避免重复克隆同名目录报错）
	rm -rf "$REPO_PATH"
	git clone --depth=1 --single-branch --branch "$PKG_BRANCH" "https://github.com/$PKG_REPO.git" "$REPO_PATH"

	# 处理克隆的仓库
	if [[ "$PKG_SPECIAL" == "pkg" ]]; then
		find "$REPO_PATH" -mindepth 1 -maxdepth 3 -type d -iname "*$PKG_NAME*" -prune -exec cp -rf {} ./package/ \;
		rm -rf "$REPO_PATH"
	elif [[ "$PKG_SPECIAL" == "name" ]]; then
		rm -rf "./package/$PKG_NAME"
		mv -f "$REPO_PATH" "./package/$PKG_NAME"
	fi
}

# 主题与核心增强组件（同步原作者 VIKINGYFY 仓库）
UPDATE_PACKAGE "luci-theme-argon" "sbwml/luci-theme-argon" "openwrt-25.12"
UPDATE_PACKAGE "viking" "VIKINGYFY/packages" "main" "" "axonhub diskmanager gecoosac miniupnpd sing-box luci-app-homeproxy luci-app-timewol luci-app-upnp luci-app-wolplus luci-app-wolultra"

# 代理与分流备选插件
UPDATE_PACKAGE "nikki" "nikkinikki-org/OpenWrt-nikki" "main"
UPDATE_PACKAGE "openclash" "vernesong/OpenClash" "dev" "pkg"
UPDATE_PACKAGE "passwall2" "Openwrt-Passwall/openwrt-passwall2" "main" "pkg"
UPDATE_PACKAGE "mosdns" "sbwml/luci-app-mosdns" "v5" "" "v2dat"

# 组网、NAT穿透、转发与实用工具插件（全部采用最新原作者仓库，tailscale 界面直接使用官方源 luci-app-tailscale-community）
UPDATE_PACKAGE "easytier" "EasyTier/luci-app-easytier" "main"
UPDATE_PACKAGE "lucky" "gdy666/luci-app-lucky" "main"
UPDATE_PACKAGE "partexp" "sirpdboy/luci-app-partexp" "main"
UPDATE_PACKAGE "luci-app-advancedplus" "sirpdboy/luci-app-advancedplus" "main"
UPDATE_PACKAGE "luci-app-socat" "Lienol/openwrt-package" "main" "pkg"
UPDATE_PACKAGE "luci-app-onliner" "danchexiaoyang/luci-app-onliner" "main" "pkg"
UPDATE_PACKAGE "natmapt" "muink/openwrt-natmapt" "master"
UPDATE_PACKAGE "stuntman" "muink/openwrt-stuntman" "master"
UPDATE_PACKAGE "luci-app-natmapt" "muink/luci-app-natmapt" "master"

# 5G 模块与 IPTV 扩展插件
UPDATE_PACKAGE "qmodem" "FUjr/QModem" "main"
UPDATE_PACKAGE "luci-app-gpoint" "Kodo-kakaku/luci-app-gpoint" "main"
UPDATE_PACKAGE "luci-app-xupnpd" "Kuron88/luci-app-xupnpd" "main"

#更新软件包版本
UPDATE_VERSION() {
	local PKG_NAME=$1
	local PKG_MARK=${2:-false}
	local TARGET_VERSION=${3:-}
	local PKG_FILES=$(find ./package/ ./feeds/packages/ -maxdepth 3 -type f -wholename "*/$PKG_NAME/Makefile")

	if [ -z "$PKG_FILES" ]; then
		echo "$PKG_NAME not found!"
		return
	fi

	echo -e "\n$PKG_NAME version update has started!"

	local CURL_AUTH=()
	if [ -n "${GITHUB_TOKEN:-}" ]; then
		CURL_AUTH=(-H "Authorization: Bearer $GITHUB_TOKEN")
	fi

	for PKG_FILE in $PKG_FILES; do
		local PKG_REPO=$(grep -Po "PKG_SOURCE_URL:=https://.*github.com/\K[^/]+/[^/]+(?=.*)" "$PKG_FILE" | head -1)
		local PKG_TAG=""
		local NEW_VER=""

		if [ -n "$TARGET_VERSION" ]; then
			PKG_TAG="v$TARGET_VERSION"
			NEW_VER="$TARGET_VERSION"
		else
			PKG_TAG=$(curl -sL "${CURL_AUTH[@]}" "https://api.github.com/repos/$PKG_REPO/releases" | \
				jq -r 'if type=="array" then map(select(.prerelease == '"$PKG_MARK"')) | first | .tag_name // empty else empty end')
			NEW_VER=$(echo "$PKG_TAG" | sed -E 's/[^0-9]+/\./g; s/^\.|\.$//g')
		fi

		if [ -z "$NEW_VER" ]; then
			echo "Failed to fetch release version for $PKG_NAME ($PKG_REPO), keeping existing version."
			continue
		fi

		local OLD_VER=$(grep -Po "PKG_VERSION:=\K.*" "$PKG_FILE")
		local OLD_URL=$(grep -Po "PKG_SOURCE_URL:=\K.*" "$PKG_FILE")
		local OLD_FILE=$(grep -Po "PKG_SOURCE:=\K.*" "$PKG_FILE")
		local OLD_HASH=$(grep -Po "PKG_HASH:=\K.*" "$PKG_FILE")

		local PKG_URL=$([[ "$OLD_URL" == *"releases"* ]] && echo "${OLD_URL%/}/$OLD_FILE" || echo "${OLD_URL%/}")

		local NEW_URL=$(echo "$PKG_URL" | sed "s/\$(PKG_VERSION)/$NEW_VER/g; s/\$(PKG_NAME)/$PKG_NAME/g")
		local NEW_HASH=$(curl -sL "$NEW_URL" | sha256sum | cut -d ' ' -f 1)

		echo "old version: $OLD_VER $OLD_HASH"
		echo "target version: $NEW_VER $NEW_HASH"

		if [ -n "$TARGET_VERSION" ] || ([[ "$NEW_VER" =~ ^[0-9].* ]] && dpkg --compare-versions "$OLD_VER" lt "$NEW_VER"); then
			sed -i "s/PKG_VERSION:=.*/PKG_VERSION:=$NEW_VER/g" "$PKG_FILE"
			sed -i "s/PKG_HASH:=.*/PKG_HASH:=$NEW_HASH/g" "$PKG_FILE"
			echo "$PKG_FILE version has been updated to $NEW_VER!"
		else
			echo "$PKG_FILE version is already the latest!"
		fi
	done
}

#UPDATE_VERSION "软件包名" "测试版，true，可选，默认为否" "指定版本，可选"
#UPDATE_VERSION "sing-box"
UPDATE_VERSION "tailscale"

#引入私有扩展脚本（与上游 VIKINGYFY 保持一致）
if [ -f "$GITHUB_WORKSPACE/Scripts/PRIVATE.sh" ]; then
	source "$GITHUB_WORKSPACE/Scripts/PRIVATE.sh"
fi
