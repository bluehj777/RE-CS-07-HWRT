# ImmortalWrt-OpenWRT-CI (JDCloud RE-CS-07)

专为 **京东云太乙有线路由器（JDCloud RE-CS-07 / Qualcomm IPQ6010）** 打造的云编译项目，同时作为个人多机型路由器定制固件的标准母版底座。

本项目参考了 [VIKINGYFY/OpenWRT-CI](https://github.com/VIKINGYFY/OpenWRT-CI) 与 [FUjr/QModem](https://github.com/FUjr/QModem)，针对单机型深度精简、纯 `nftables` (`fw4`) 转发架构、自建镜像源隐私保护及开箱即用体验进行了系统定制。

---

## 一、 源码与底层特性

- **上游源码**：`https://github.com/VIKINGYFY/immortalwrt.git`（`owrt` 分支，Linux `6.18` 内核 + OpenSSL `3.5.x`）
- **纯血 `nftables` 与硬件加速**：
  - **有线网口加速**：原生 **Qualcomm PPE 硬件流量卸载** + `luci-app-qca-ppe-qos` 硬件级队列管理
  - **USB 外设转发**：保留 `kmod-nss-wifi-drv` 驱动并启用 NSS Core 0 非无线数据面卸载，支持 **USB 5G 模块（Raw-IP）与 USB 网卡硬件转发加速**（注：上游 `nss-wifi` 内置开机 120 秒防崩溃熔断保护，若刚开机前 2 分钟内立刻重启/断电会残留 `/etc/nss-wifi.pending` 导致下次跳过 NSS Core 0；遇此情况执行 `rm -f /etc/nss-wifi.pending && reboot` 并等满 2 分钟即可恢复）
  - **NAT 增强**：集成 **SONiC FullCone NAT**（`fullconenat-sonic` + `luci-app-fullconenat-sonic`，原生挂载 `nftables`）
  - **内存释放优化**：彻底裁剪无用无线驱动与射频固件，切换 `ipq6018-nowifi` 设备树释放无线 Q6 预留内存（实机可用内存达 **1.87 GB / 2 GB**）
- **双包管理格式支持（`PKG_FMT`）**：
  - 手动触发构建时可自由选择输出 **`ipk`（默认，`opkg`）**、**`apk`（`apk-tools`）** 或 **`both`（双机并行同时构建 IPK 与 APK 两套固件及独立缓存）**

---

## 二、 系统预设与开箱即用优化

- **基础管理信息**：
  - 默认管理地址：`http://192.168.88.1` 或 `https://192.168.88.1`（HTTP 80 / HTTPS 443 双栈监听，不强制跳转，内置 RSA 2048 位自签名证书与私网访问放行）
  - 默认用户名 / 密码：`root` / 无密码（主机名：`HWRT`）
- **界面与菜单规范**：
  - 采用 Argon `openwrt-25.12` 原生蓝紫主题（空白登录背景），区分登录页精简页脚与后台右下角编译日期 + Lua 兼容状态标识
  - 左侧主菜单固定为清爽结构，并将 **「重启」提级至一级主菜单（「退出」正上方）**
  - 统一规范服务菜单中英文命名（如 `frp Client` / `frp 客户端`、`WOL Ultra` / `网络唤醒`）
- **关键服务调优**：
  - **Tailscale 防断流保护**：底层默认注入 `TS_DEBUG_DISABLE_SRC_VALID_MARK=1` 防止篡改 `src_valid_mark`（`tailscale#19860`），同时默认勾选禁用防火墙配置（`disable_fw_config='1'` / `--netfilter-mode=off`），避免大内网 CGNAT（`100.64.0.0/10`）环境下拦截路由器本机透明代理流量
  - **UPnP 双场景自适应**：默认开启 UPnP IGD & PCP/NAT-PMP，动态读取真实 WAN 速率，兼顾公网拨号与大内网/二级路由环境
  - **安全与网络细节**：网页终端 `ttyd` 默认关闭（按需网页勾选即开）；默认关闭 DNS 重绑定保护以兼容企业私网 DNS；网络诊断默认地址设为 `www.baidu.com`；HomeProxy 连通性检测精简为百度与 Google

---

## 三、 软件包分层与自建软件源设计

- **固件核心内置 (`=y`)**：
  - 集成 Argon 主题、HomeProxy（配套 `sing-box` 与自动更新 `.srs` 规则集）、Tailscale（原生 JS 社区版）、OpenConnect、Samba4、DDNS（含 Cloudflare / DNSPod）、frp 客户端、UPnP、网络唤醒（WOL Ultra）、在线终端监控（Onliner）、定时重启、释放内存、TTYD、uHTTPd 管理及完整 USB 3.0 存储/网卡内核驱动。
- **全场景按需扩展包 (`=m`，不占固件体积与常驻进程)**：
  - **代理与分流备选**：PassWall2（含 `xray-core`，支持 XHTTP 等新协议）、OpenClash、Nikki、MosDNS、SmartDNS
  - **三大运营商 IPTV 全家桶**：`rtp2httpd`（电信/联通/移动 FCC 秒换台与 RTSP 回看代理）、`msd_lite`、`udpxy`、`xupnpd`、`omcproxy`（含移动 IPv6 MLDv2 组播）、`igmpproxy`、`smcroute` 及 `macvlan`/`ipvlan`/RTSP NAT 穿透内核模块
  - **5G 通信模块管理**：`QModem` 全家桶、短信转发及通用 USB / PCIe 5G 模组驱动
  - **扩展网络与系统工具**：Lucky、EasyTier、ZeroTier、NATMap、Socat、MWAN3、WireGuard、进阶设置（AdvancedPlus）、磁盘管理（DiskManager + smartmontools）、分区扩容（PartExp）、SQM、ACME、网络打印、iOS USB 共享（`usbmuxd`）等
- **自建源隐私保护与官方补充源**：
  - 每次编译自动将内核模块与全部 `=m` 插件按镜像站 `snapshots/` 目录结构打包为 `immortalwrt-snapshots-*.tar.gz`，服务端一步解压即可上线
  - 固件内默认使用隐私占位域名 `xxx.xxxx.xxx`；刷机后在 SSH 执行 **`set-mirror <您的真实域名>`** 即可一键替换为私有软件源（自动兼容 `opkg` 与 `apk`）
  - 同时为 `APK` 固件自动配置官方稳定版 `packages-25.12` 纯用户态补充源，为 `IPK` 固件在 `customfeeds.conf` 预置带注释的 `packages-24.10` 补充源备忘

---

## 四、 GitHub Actions 工作流说明（全手动触发）

本项目所有工作流均已关闭自动定时任务，统一采用手动按需触发：

| 工作流名称 | 文件路径 | 用途与触发时机 |
| :--- | :--- | :--- |
| **`QCA-ALL`** | `.github/workflows/QCA-ALL.yml` | **主力正式固件编译入口**：手动选择 `ipk` / `apk` / `both` 编译并自动发布 GitHub Releases |
| **`WRT-TEST`** | `.github/workflows/WRT-TEST.yml` | **配置核验与排错入口**：默认勾选 `TEST=true`，约 3~5 分钟快速生成并导出最终 `.config` |
| **`WRT-CORE`** | `.github/workflows/WRT-CORE.yml` | **公用编译核心流水线**：供上述入口内部调用（含宿主 Rust/Go/LLVM 加速与缓存世代轮替） |
| **`Auto-Clean`** | `.github/workflows/Auto-Clean.yml` | **旧版本清理**：手动触发清理过期 Releases（保留最新 9 个）与运行日志，完成后联动触发 `QCA-ALL` |
| **`Cache-Clean`** | `.github/workflows/Cache-Clean.yml` | **编译缓存清空**：仅在怀疑缓存污染、需彻底重建交叉编译工具链时手动触发 |

---

## 五、 目录结构

- `.github/workflows/` —— GitHub Actions 编译、测试与缓存管理工作流（全中文注释）
- `.github/scripts/` —— Runner 宿主 Rust / Go / LLVM / Python 构建加速与诊断报告脚本
- `Scripts/` —— 第三方插件拉取（`Packages.sh`）、源码修补（`Handles.sh`）与双阶段系统定制（`Settings.sh`）
- `Config/` —— 设备平台配置（`IPQ60XX-WIFI-NO.txt`）、通用软件清单（`GENERAL.txt`）与快速测试配置（`TEST.txt`）
