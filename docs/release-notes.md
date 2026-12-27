po0-clash v6.4.10（Android 后台耗电紧急修复版）：彻底修复 `v6.4.9` 用量统计引起的后台异常耗电问题（1 小时约 300–350 mAh），并优化息屏/Doze、TUN 协议栈与后台轮询开销。

> 说明：本次更新仅针对 **Android（arm64-v8a）** 发布；桌面端（Windows / macOS）维持 `v6.4.9`，无需更新。

## 本次修复与优化

### 修复 `core/usage.go` 异常耗电回归（`v6.4.9` 核心元凶）
- **修复落盘失败 100% CPU 死循环**：当 gzip 落盘遇到瞬时 I/O 错误时不再立即无限重试，改为记录失败次数并按指数退避（上限 30 分钟）
- **自适应采样与落盘节奏**：长连接存在时采样间隔由 `5s` 调整为前台 `30s` / 后台与息屏 `120s`；Android 落盘间隔调整为前台 `10m` / 后台与息屏 `30m`，并在进入 Doze、息屏（距上次落盘 ≥2 分钟）及停止 TUN 时安全落盘一次
- **Doze 完全休眠**：系统进入 Doze 挂起时完全停止用量采样与落盘定时器；压缩归档改为每小时最多一次，降低连接加入时的唤醒频率
- **降低堆占用**：Android 活跃连接跟踪上限由 `4096` 降至 `512`，超过 `2s` 的已关闭短连接首轮扫描即回收

### 息屏与 Doze 策略修复
- **移除非 Doze 假挂起**：去掉息屏 3 分钟后强行 `Core.suspended(true)` 导致后台应用断连重连风暴与基带唤醒的逻辑，仅在真正进入 Doze（`!screenOn && isDeviceIdle`）时挂起内核
- **原生息屏状态联动**：新增 `Core.setScreenOn(on)` JNI 接口，息屏即停止批量事件推送并切入后台低功耗节奏
- **降低亮屏探测风暴与通知轮询**：恢复健康检查门槛调整为 `120s` 挂起时长 / `600s` 冷却；通知栏速度轮询由 `3s / 10s` 放宽至 `5s / 15s`

### Android TUN 栈、GC 与订阅策略优化
- **默认 TUN 栈一次性迁移为 `system`**：自动将 Android 上默认的 `mixed` 栈迁移为 `system`（保留显式选择的 `gvisor` / `system`，桌面端维持 `mixed`），消除 gVisor 用户态 UDP/QUIC 协议栈的额外内存与逐包 CPU 消耗
- **缓解 Go GC 抖动**：Android `GOMEMLIMIT` 由 `96 MiB` 上调至 `160 MiB`
- **放宽后台检查与更新频率**：Android 自动组与 provider 健康检查间隔下限 `900s -> 1800s`，`proxy-providers` / `rule-providers` 正数 `interval` 下限 `86400s`（24 小时）

## 升级与安装说明

### Android（8.0+ / arm64-v8a）
- 可直接在应用内「关于 → 检查更新」一键下载并覆盖升级
- 产物：`po0-clash-6.4.10-android-arm64-v8a.apk` 与 `po0-clash-6.4.10-android-sha256.txt`
