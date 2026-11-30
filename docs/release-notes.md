po0-clash v6.4.6：面向国内 Android 日常重度使用场景的深度续航与待机功耗优化。

## 本次更新

- 未选中分组零后台探活：唤醒仅重测当前规则/选中路径实际使用的代理组，未选中的 `fallback` / `url-test` / `load-balance` 不会后台主动发起健康检查
- 放缓订阅内测速周期：Android 下强制 `fallback` / `url-test` / `load-balance` 与 `proxy-providers` 启用 `lazy: true` 并将健康检查间隔下限抬高至 `900s`
- 国内应用首次自动绕过 VPN：首次启动自动识别纯国内应用并写入排除列表直连，同时扩充主流国产 App 识别并严格排除常见海外应用（如 Telegram、Discord、Twitter、ChatGPT 等）
- 精简建连与默认 DNS 开销：Android 强制关闭高耗电并发 TCP 竞速（`tcp-concurrent`），关闭 VPN 下冗余本地 HTTP `systemProxy`，Fake-IP 默认收敛为单 DoH + `respect-rules: true` + `arc` 缓存
- 息屏空闲软休眠 & 信号降噪：息屏 3 分钟且连续 30 秒无有效流量时主动进入核心低功耗态（亮屏瞬时恢复）；过滤 `NetworkObserveModule` 中频繁信号波动触发的无效回调

## 升级说明

- 从 `v6.4.5` 可直接在应用「关于 → 检查更新」中一键 OTA 覆盖安装；已有配置、节点、分流与加白设置保留
- 若此前已手动配置过「分应用代理 / 访问控制」，你的原有列表将被完整保留不被覆盖

## 安装

- Android：`po0-clash-6.4.6-android-arm64-v8a.apk`（主流机型），另提供 `armeabi-v7a` 和 `x86_64` 版本，以及 `po0-clash-6.4.6-android-sha256.txt` 校验文件
