po0-clash v6.4.7：修复 Windows 11 TUN 下 DNS 泄漏并新增 Windows 64 位安装包，同时带来 Android 多线程后台 OTA 与加白页原生风格重构。

## 本次更新

### Windows 11 / 桌面端
- **修复 Windows TUN 约 15% DNS 泄漏**：不再将 `124.221.69.228/32` 写入 `tun.route-exclude-address`，保留完整 `0.0.0.0/0` 默认路由在 TUN 网卡上，避免局域网 DHCP DNS 绕过 `dns-hijack` 直接从物理网卡泄漏；加白请求继续由首条 `DIRECT` 规则与 `po0-direct` 入口保证真实出口直连
- **发布 Windows 64 位（amd64）安装包与便携版**：基于原版 FlClash 架构 + `Po0ClashHelperService` Windows 服务提权，无需每次手动以管理员运行主程序

### Android / OTA / 界面
- **多线程分片后台 OTA**：GitHub Release 下载升级支持 4 路并发 HTTP `Range` 分片下载与断点重试；下载过程可收起至后台，应用内通知栏静默显示进度，下载完成自动拉起安装（后台时推送点击直装通知）
- **安装包零残留**：升级覆盖安装后与冷启动时自动清理历史 `.apk` / `.part*` 缓存
- **加白页重构（FlClash 原生分组风格）**：状态栏、开关与参数收敛为统一分组卡片，Token 与实时加白状态合并展示，减少多余分隔与大小不一的浮块

## 升级与安装说明

### Windows 10 / 11（64 位 amd64）
- 安装包：`po0-clash-6.4.7-windows-amd64-setup.exe`（也提供便携压缩包 `po0-clash-6.4.7-windows-amd64.zip` 与 `po0-clash-6.4.7-windows-amd64-sha256.txt`）
- **提示**：当前 Windows 产物未附加商业代码签名证书。若 SmartScreen 提示未知发布者，可点击「更多信息 → 仍要运行」；如系统开启了 Windows 11「智能应用控制（Smart App Control）」拦截未签名程序，需在「Windows 安全中心 → 应用和浏览器控制」中关闭，或从源码自签构建

### Android（8.0+）
- 从 `v6.4.5` / `v6.4.6` 可直接在「关于 → 检查更新」中一键 OTA 覆盖升级
- 产物：`po0-clash-6.4.7-android-arm64-v8a.apk`（主流机型）、`armeabi-v7a`、`x86_64` 与 `po0-clash-6.4.7-android-sha256.txt`
