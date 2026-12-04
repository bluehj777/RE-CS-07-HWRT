#!/bin/bash
# ==============================================================================
# 脚本名称：Packages.sh
# 作用说明：拉取第三方插件源码、替换官方 feeds 中的同名旧包，并自动同步核心二进制组件版本（当前目录：./wrt/）
# ==============================================================================

# 拉取与替换第三方软件包函数
# 用法：UPDATE_PACKAGE <包名关键字> <GitHub作者/仓库名> <分支名> [特殊模式: pkg|name] [额外需清理的同名包列表]
# 参数说明：
#   $1 PKG_NAME    : 目标插件名称（用于清理旧包及 pkg/name 模式定位）
#   $2 PKG_REPO    : GitHub 仓库路径（格式：owner/repo）
#   $3 PKG_BRANCH  : 克隆的指定分支名
#   $4 PKG_SPECIAL : 可选提取模式：
#                    - 留空  ：直接将整个仓库克隆至 ./package/<仓库名>
#                    - "pkg" ：从大杂烩仓库中仅提取匹配 *PKG_NAME* 的子目录至 ./package/（使用 _tmp_ 临时目录防同名误删）
#                    - "name"：克隆后将目录重命名为 ./package/<PKG_NAME>
#   $5 Custom List : 可选，空格分隔的额外包名列表，一并从 feeds/luci 与 feeds/packages 中剔除以防包定义冲突
UPDATE_PACKAGE() {
	local PKG_NAME=$1
	local PKG_REPO=$2
	local PKG_BRANCH=$3
	local PKG_SPECIAL=$4
	local PKG_LIST=("$PKG_NAME" $5)
	local REPO_NAME=${PKG_REPO#*/}
	local REPO_PATH="./package/$REPO_NAME"

	echo " "

	# 步骤1：删除官方 feeds 中已存在的同名或关联旧包，避免编译期 Makefile 覆盖冲突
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

	# 若为 pkg 子目录提取模式，先克隆到临时目录，防止仓库名与子包名相同时删除临时目录误删提取结果
	if [[ "$PKG_SPECIAL" == "pkg" ]]; then
		REPO_PATH="./package/_tmp_$REPO_NAME"
	fi

	# 步骤2：浅克隆目标 GitHub 仓库最新代码
	rm -rf "$REPO_PATH"
	git clone --depth=1 --single-branch --branch "$PKG_BRANCH" "https://github.com/$PKG_REPO.git" "$REPO_PATH"

	# 步骤3：按指定模式整理目录结构
	if [[ "$PKG_SPECIAL" == "pkg" ]]; then
		find "$REPO_PATH" -mindepth 1 -maxdepth 3 -type d -iname "*$PKG_NAME*" -prune -exec cp -rf {} ./package/ \;
		rm -rf "$REPO_PATH"
	elif [[ "$PKG_SPECIAL" == "name" ]]; then
		rm -rf "./package/$PKG_NAME"
		mv -f "$REPO_PATH" "./package/$PKG_NAME"
	fi
}

# 1. 主题与核心增强组件（同步上游 VIKINGYFY 维护的配套包：含新版 HomeProxy、匹配的 sing-box、WOL Ultra、磁盘管理等）
UPDATE_PACKAGE "luci-theme-argon" "sbwml/luci-theme-argon" "openwrt-25.12"
UPDATE_PACKAGE "viking" "VIKINGYFY/packages" "main" "" "axonhub diskmanager gecoosac miniupnpd sing-box luci-app-homeproxy luci-app-timewol luci-app-upnp luci-app-wolplus luci-app-wolultra"

# 2. 科学上网与 DNS 分流备选插件（编译为 =m 独立安装包备用，覆盖 XHTTP / Clash Meta / MosDNS 等场景）
UPDATE_PACKAGE "nikki" "nikkinikki-org/OpenWrt-nikki" "main"
UPDATE_PACKAGE "openclash" "vernesong/OpenClash" "dev" "pkg"
UPDATE_PACKAGE "passwall2" "Openwrt-Passwall/openwrt-passwall2" "main" "pkg"
UPDATE_PACKAGE "mosdns" "sbwml/luci-app-mosdns" "v5" "" "v2dat"

# 3. 异地组网、NAT 穿透、端口转发与系统实用工具（Tailscale Web 界面直接采用官方源原生 JS 版 luci-app-tailscale-community）
UPDATE_PACKAGE "easytier" "EasyTier/luci-app-easytier" "main"
UPDATE_PACKAGE "lucky" "gdy666/luci-app-lucky" "main"
UPDATE_PACKAGE "partexp" "sirpdboy/luci-app-partexp" "main"
UPDATE_PACKAGE "luci-app-advancedplus" "sirpdboy/luci-app-advancedplus" "main"
UPDATE_PACKAGE "luci-app-socat" "Lienol/openwrt-package" "main" "pkg"
UPDATE_PACKAGE "luci-app-onliner" "danchexiaoyang/luci-app-onliner" "main" "pkg"
UPDATE_PACKAGE "natmapt" "muink/openwrt-natmapt" "master"
UPDATE_PACKAGE "stuntman" "muink/openwrt-stuntman" "master"
UPDATE_PACKAGE "luci-app-natmapt" "muink/luci-app-natmapt" "master"

# 4. 5G 移动通信模块管理 (QModem) 与 IPTV 扩展插件
UPDATE_PACKAGE "qmodem" "FUjr/QModem" "main"
UPDATE_PACKAGE "luci-app-gpoint" "Kodo-kakaku/luci-app-gpoint" "main"
UPDATE_PACKAGE "luci-app-xupnpd" "Kuron88/luci-app-xupnpd" "main"

# 自动追踪并更新软件包 Makefile 中的上游 Release 版本号与源码 SHA256 校验值
# 用法：UPDATE_VERSION <软件包名> [是否包含预发布版: true|false，默认 false] [强制指定版本号，可选]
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

	# 若存在 GITHUB_TOKEN 则附带鉴权头，避免 GitHub API 匿名请求触发频率限制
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

		# 仅当上游新版本号大于当前 Makefile 版本号（或显式指定了目标版本）时才执行替换
		if [ -n "$TARGET_VERSION" ] || ([[ "$NEW_VER" =~ ^[0-9].* ]] && dpkg --compare-versions "$OLD_VER" lt "$NEW_VER"); then
			sed -i "s/PKG_VERSION:=.*/PKG_VERSION:=$NEW_VER/g" "$PKG_FILE"
			sed -i "s/PKG_HASH:=.*/PKG_HASH:=$NEW_HASH/g" "$PKG_FILE"
			echo "$PKG_FILE version has been updated to $NEW_VER!"
		else
			echo "$PKG_FILE version is already the latest!"
		fi
	done
}

# 自动升级核心组件版本（注：sing-box 由 VIKINGYFY/packages 与 HomeProxy 严格配套维护，故不单独覆盖）
# UPDATE_VERSION "sing-box"
UPDATE_VERSION "tailscale"

# 可选扩展钩子：若本地存在私有脚本 Scripts/PRIVATE.sh 则自动加载执行（同步上游 VIKINGYFY 设计）
if [ -f "$GITHUB_WORKSPACE/Scripts/PRIVATE.sh" ]; then
	source "$GITHUB_WORKSPACE/Scripts/PRIVATE.sh"
fi
