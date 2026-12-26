po0-clash v6.4.9：新增节点与域名双维度流量统计、分时段可视化图表、实时连接与命中规则审计，外部控制器 `/traffic/nodes` & `/traffic/domains` REST API，以及 gzip 紧凑持久化与上游关键修复同步。

## 本次更新

### 节点 / 域名流量统计、可视化与实时规则审计
- **「活动 → 用量」全新页面**：支持 **节点 / 域名** 双维度切换、`24小时 / 7天 / 30天 / 全部` 分时段统计、总览 KPI（总流量 / 下载 / 上传 / 连接数 / 本地存储占用）、`CustomPainter` 堆叠柱状图（支持点击/悬停查看精确时段与连接数）、搜索、排序、包含直连开关以及一键清除确认
- **实时活跃连接与分流规则审计**：
  - 节点排行行实时展示当前活跃连接数与常走域名（前 3 项）
  - 域名排行行实时展示最近命中规则（如 `GEOSITE,github`）与活跃连接数
  - 点击任意节点或域名下钻即可查看该对象当前的**实时活跃连接明细**（目标域名、端口、协议、进程、命中规则、完整代理链路与实时上下行流量）
- **外部控制器 REST API（复用既有鉴权与 CORS）**：
  - `GET /traffic/nodes?range=24h|7d|30d|all&includeDirect=false&includeLive=false&node=&limit=0`
  - `GET /traffic/nodes/{name}?range=24h|7d|30d|all`
  - `GET /traffic/nodes/{name}/connections`（返回当前实时走了谁、命中的分流规则与进程）
  - `DELETE /traffic/nodes` 与 `DELETE /traffic/nodes/{name}`
  - `GET /traffic/domains?range=24h|7d|30d|all&includeDirect=false&includeLive=false&domain=&limit=0`
  - `GET /traffic/domains/{domain}?range=24h|7d|30d|all`
  - `DELETE /traffic/domains` 与 `DELETE /traffic/domains/{domain}`

### 极致性能开销与数据占用优化
- **零热路径开销、空闲零 CPU**：不拦截包读写热路径，仅在活跃连接存在时每 5s 增量采样，并通过短连接退出回采确保毫秒级请求不漏记；无活跃连接时采样器完全休眠
- **gzip 紧凑压缩持久化（`node_usage.json.gz`）**：采用 `gzip.BestSpeed` 与短字段名 JSON（自动迁移并清理旧 `node_usage.json`），60s 脏写防抖（退出/清空立即原子落盘）；实时连接与规则明细均按需计算、零额外落盘
- **双层有界滚动聚合**：节点小时桶保留 7 天（每桶最多 128 节点）→ 日桶保留 90 天；域名小时桶保留 7 天（最多 64 域名）→ 日桶保留 30 天（最多 200 域名），超出部分自动合并进 `Other`

### 上游修复同步
- **po0 双加白地址自动回退**：同步主备地址（`43.142.1.200` + `124.221.69.228`），支持失败自动切换并记住最近可用节点，两地址同步加入 `DIRECT` 规则与 Android VPN 路由排除
- **残缺 DNS 配置兜底补全**：订阅开启 `dns.enable: true` 但缺失或留空 `nameserver` / `default-nameserver` 时自动用默认解析器补齐，避免 DNS 绕过隧道
- **Windows TUN 禁止 po0 普通 socket 回退**：防止 Windows TUN 完整默认路由将普通 socket 吸进代理节点

## 升级与安装说明

### Android（8.0+）
- 可直接在应用内「关于 → 检查更新」一键分片下载并覆盖升级
- 产物：`po0-clash-6.4.9-android-arm64-v8a.apk`（主流机型）、`armeabi-v7a`、`x86_64` 与 `po0-clash-6.4.9-android-sha256.txt`

### Windows 10 / 11（64 位 amd64）
- 已安装用户可直接在应用内「检查更新」自动下载并启动 `setup.exe`；首次安装可下载 `po0-clash-6.4.9-windows-amd64-setup.exe` 或便携版 `po0-clash-6.4.9-windows-amd64.zip`（附 `po0-clash-6.4.9-windows-amd64-sha256.txt`）

### macOS（Apple Silicon M 芯片 / arm64）
- 命令行一键安装：
  `curl -fsSL https://github.com/TipsY14/po0-clash/releases/download/v6.4.9/install-macos.sh | bash`
- 或下载 `po0-clash-6.4.9-macos-arm64.dmg` 拖入「应用程序」（附 `po0-clash-6.4.9-macos-arm64-sha256.txt`）；若未公证触发 Gatekeeper 拦截，执行 `xattr -dr com.apple.quarantine /Applications/po0-clash.app`
