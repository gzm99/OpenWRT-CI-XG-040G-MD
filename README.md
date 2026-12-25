# OpenONU-CI-XG-040G-MD

基于 [OpenONU/OpenONU](https://github.com/OpenONU/OpenONU) 的轻量级 GitHub Actions 云编译仓库。

每次构建自动拉取最新 `OpenONU/OpenONU` 源码，默认切换为 **Linux 6.18 LTS**（可手动切到 `7.4`），并在其原生功能基础上移植 **AdGuardHome** 与 **rtp2httpd**（均含简体中文 LuCI 界面），同时产出 **UBI `.itb`** 与 **原厂分区布局 `.bin`** 两种格式固件。

> 本仓库已替代原有的 VIKINGYFY `OpenWRT-CI` 编译方案，零源码冲突、易跟随上游更新。

---

## 支持机型与固件格式

| 设备 Profile | 说明 | 适用引导 | 产出文件 |
| :--- | :--- | :--- | :--- |
| `nokia_xg-040g-md` | Nokia / Bell XG-040G-MD（带 USB） | **原厂 U-Boot** | `squashfs-sysupgrade.bin`、`factory-kernel.bin`、`factory-rootfs.bin` |
| `nokia_xg-040g-md-ubi` | Nokia / Bell XG-040G-MD（带 USB） | **UBI 新 U-Boot**（如 `pbs05/uboot-an758x`） | `squashfs-sysupgrade.itb`、`initramfs-recovery.itb` |
| `nokia_xg-040g-tf-ubi` | Nokia / Bell XG-040G-TF（无 USB） | **UBI 新 U-Boot** | `squashfs-sysupgrade.itb`、`initramfs-recovery.itb` |

> **刷机提醒**：
> - 刷机前务必备份原机 `bosa`、`ri` 等光学校准与身份分区，丢失可能导致光猫无法注册。
> - **原厂布局 `.bin` 与 UBI `.itb` 互不兼容，切勿跨布局刷写。**
> - 刷写前请核对 Release 附带的 `SHA256SUMS.txt`。

---

## 内置功能

### 移植自原项目的插件
- **AdGuardHome**（`adguardhome` + `luci-app-adguardhome` + 中文包）：使用 OpenONU 默认官方 OpenWrt feeds 原生编译。
- **rtp2httpd**（`rtp2httpd` + `luci-app-rtp2httpd` + 中文包）：构建时从 `immortalwrt/packages` 与 `immortalwrt/luci`（`master` 分支）稀疏检出并自动适配 `luci.mk` 路径。
- 以上配置目录（`/etc/adguardhome`、`/etc/config/adguardhome`、`/etc/config/rtp2httpd`）已自动加入 `sysupgrade.conf` 保留清单。

### OpenONU 原生能力
- Airoha AN7581 PON 协议栈、L2B/PPE 硬件加速、SkyHigh SPI-NAND 闪存修复、组播 GEM 硬件门控；
- `DAE` + `Honk` eBPF 透明代理、FullCone NAT、默认 `nf_conntrack_max=65536`；
- USB 3.0 自动挂载 + Samba 4、WireGuard、Tailscale、SQM、`luci-app-airoha-npu`；
- `luci-theme-openonu` 毛玻璃主题与首页实时 4 图表遥测面板（默认简体中文 + HTTPS）。

---

## 触发云编译

进入仓库 **Actions** → 选择 **`Build OpenONU XG-040G-MD / TF (AdGuardHome + rtp2httpd)`** → **Run workflow**：

| 参数 | 默认值 | 说明 |
| :--- | :--- | :--- |
| `kernel_version` | `6.18` | 可选 `6.18`（LTS 稳定版）或 `7.4`（跟随 OpenONU 主线） |
| `openonu_ref` | `main` | 上游 `OpenONU/OpenONU` 的分支、Tag 或 commit SHA |
| `test_config_only` | `false` | 勾选后仅执行 `feeds`、`inject-custom.sh`、`make defconfig` 与配置硬断言，并上传 `.config`，不执行完整编译 |

> 建议首次运行或调整插件后，先勾选 `test_config_only=true` 快速校验配置无误，再正式触发完整编译。

---

## 继续追加其他插件

- **OpenWrt 官方 feeds 已有的插件**：直接在 [`configs/custom.config`](configs/custom.config) 添加 `CONFIG_PACKAGE_<pkg>=y` 即可。
- **仅 ImmortalWrt 或第三方仓库有的插件**：在 [`scripts/inject-custom.sh`](scripts/inject-custom.sh) 中按 `rtp2httpd` 的稀疏检出模板拉取到 `package/custom/`，再在 [`configs/custom.config`](configs/custom.config) 启用，并按需补充到 [`.github/workflows/build-openonu.yml`](.github/workflows/build-openonu.yml) 的 `assert_cfg` 断言中。

---

## 目录结构

```text
.github/workflows/build-openonu.yml  # GitHub Actions 云编译主工作流
configs/custom.config                # 叠加在 OpenONU common.config 之上的插件配置
scripts/inject-custom.sh             # 内核切换、feeds 补丁、rtp2httpd 注入与保留列表脚本
.gitattributes                       # 统一 LF 换行符
LICENSE                              # MIT License
```
