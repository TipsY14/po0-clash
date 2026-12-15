po0-clash v6.4.8：默认关闭证书校验并外置开关、改进 URL 配置导入，新增 macOS Apple Silicon（M 芯片）安装包与全平台应用内 OTA，并针对 Windows 11 做三进程内存优化与内核同步。

## 本次更新

### 订阅导入与证书校验
- **默认关闭 TLS 证书校验（`checkCertificate: false`）**：降低代理环境或部分机场订阅链下的证书握手失败概率，并在「添加配置」页面直接外置「证书校验」开关，方便随时切换
- **URL 配置导入增强**：支持自动识别 Windows 系统代理并实现直连 / 外部代理回退，同时优化 `badCertificate` 等错误提示与 URL 首尾空白修剪

### macOS Apple Silicon（M 芯片）支持与全平台 OTA
- **新增 macOS Apple Silicon（`arm64`）官方构建**：发布 `po0-clash-6.4.8-macos-arm64.dmg`、`po0-clash-6.4.8-macos-arm64-sha256.txt` 及一键安装脚本 `install-macos.sh`（默认拉取 `TipsY14/po0-clash` Release）
- **全平台应用内 OTA 更新**：Android、Windows x64 与 macOS Apple Silicon 均支持应用内 4 路分片下载与对应平台 SHA-256 校验，下载完成后自动拉起本地安装流程（Android APK / Windows `setup.exe` / macOS `.dmg` 并尝试清理隔离属性），启动时自动清理历史更新缓存

### Windows 11 内存占用优化
- **三进程协同瘦身**：Flutter 主进程与 Go 内核进程支持 Win32 Working Set 回收；配置加载完成后主动执行 `FreeOSMemory()` 与工作集释放；Rust `Po0ClashHelperService` 改为单线程 Tokio Runtime；桌面端最小化到托盘后自动裁剪日志与请求缓存（保留最近 200 条）

### 内核同步
- **同步 `chen08209/Clash.Meta`（`FlClash` 分支 `fea29264`，基于 mihomo `v1.19.34`）**：合入 gVisor 与 easytier 内存占用优化、WireGuard / Hysteria2 / TUIC 切网重连修复、Windows `msftncsi` 默认 fake-ip 过滤修复，以及 macOS 隐藏 socket 进程匹配修复

## 升级与安装说明

### Android（8.0+）
- 可直接在应用内「关于 → 检查更新」一键分片下载并覆盖升级
- 产物：`po0-clash-6.4.8-android-arm64-v8a.apk`（主流机型）、`armeabi-v7a`、`x86_64` 与 `po0-clash-6.4.8-android-sha256.txt`

### Windows 10 / 11（64 位 amd64）
- 已安装用户可直接在应用内「检查更新」自动下载并启动 `setup.exe`；首次安装可下载 `po0-clash-6.4.8-windows-amd64-setup.exe` 或便携版 `po0-clash-6.4.8-windows-amd64.zip`（附 `po0-clash-6.4.8-windows-amd64-sha256.txt`）
- **提示**：当前 Windows 产物未附加商业代码签名证书。若 SmartScreen 提示未知发布者，可点击「更多信息 → 仍要运行」；若开启了 Windows 11「智能应用控制（Smart App Control）」拦截未签名程序，需在「Windows 安全中心 → 应用和浏览器控制」中关闭

### macOS（Apple Silicon M 芯片 / arm64）
- 命令行一键安装（自动移除隔离属性并安装到 `/Applications`）：
  `curl -fsSL https://github.com/TipsY14/po0-clash/releases/download/v6.4.8/install-macos.sh | bash`
- 或手动下载 `po0-clash-6.4.8-macos-arm64.dmg` 打开并拖入「应用程序」；若未公证触发 Gatekeeper 拦截，可在「系统设置 → 隐私与安全性」中允许运行，或执行 `xattr -dr com.apple.quarantine /Applications/po0-clash.app`
