# ImmortalWrt-OpenWRT-CI (JDCloud RE-CS-07)

专为 **京东云太乙有线路由器（JDCloud RE-CS-07 / IPQ6010）** 打造的云编译项目。

本项目参考了 [VIKINGYFY/OpenWRT-CI](https://github.com/VIKINGYFY/OpenWRT-CI) 和 [FUjr/QModem](https://github.com/FUjr/QModem) 项目，并针对单机型精简、自建软件源及扩展需求进行了深度定制。

## 源码与底层特性

- **上游源码**：`https://github.com/VIKINGYFY/immortalwrt.git`（`owrt` 主分支，Linux 6.18 内核）
- **硬件加速**：
  - 有线交换网口：原生 **Qualcomm PPE 硬件流量卸载** + `luci-app-qca-ppe-qos` 硬件级 QoS
  - USB 外设转发：内置 `kmod-nss-wifi-drv`，支持 **USB 5G 模块（Raw-IP）与 USB 网卡的 NSS 硬件转发加速**
  - NAT 增强：集成 **SONiC FullCone NAT**（`fullconenat-sonic` + `luci-app-fullconenat-sonic`）
  - 内存优化：裁剪无用无线驱动并启用 `ipq6018-nowifi` 设备树，释放无线 Q6 预留内存
- **灵活包管理格式（`PKG_FMT`）**：
  - 手动触发 Action 时可自由选择输出 **`ipk`（默认，`opkg`）**、**`apk`（`apk-tools`）** 或 **`both`（双机并行同时编译出 IPK 与 APK 两套固件）**

## 插件与自建源设计

- **固件精简内置 (`=y`)**：默认 IP `192.168.88.1`（无密码），集成 Argon 定制主题、HomeProxy（配对前沿版 Sing-Box）、Tailscale、Samba4、DDNS、Frpc、Socat、UPnP、WOL Ultra、TTYD 等核心功能。
- **全场景扩展包 (`=m`)**：
  - **代理分流备选**：PassWall2（含官方最新 `xray-core`，支持 XHTTP 等全部新协议）、OpenClash、Nikki、MosDNS、SmartDNS、Lucky
  - **三大运营商 IPTV 全家桶**：`rtp2httpd`（支持电信/联通/移动 FCC 秒换台与 RTSP 回看代理）、`msd_lite`、`udpxy`、`xupnpd`、`omcproxy`（含移动 IPv6 组播）、`igmpproxy`、`smcroute` 及单线复用/RTSP 穿透内核模块
  - **5G 模块管理**：`QModem` 全家桶与短信转发器（支持 USB 及同平台 PCIe 5G 模块）
- **自建源一键归位与隐私保护**：每次编译自动生成按 `snapshots/` 目录层级排布好的全量软件包压缩包（`immortalwrt-snapshots-*.tar.gz`），固件内默认使用隐私占位域名 `xxx.xxxx.xxx`；刷机后只需在终端执行 `set-mirror <您的真实域名>` 即可一键替换软件源域名并在线安装所有插件与内核模块。

## 目录说明

- `.github/workflows` —— 自定义 GitHub Actions 编译与清理工作流
- `.github/scripts` —— 宿主 Rust / Go / LLVM 工具链复用与构建加速脚本
- `Scripts` —— 插件拉取、源码修补与系统定制脚本
- `Config` —— 设备及通用软件包配置文件
