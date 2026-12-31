# FluxVPN

高性能、双模加密个人 VPN —— 专为 **Linux VPS（Docker Compose 部署）** 与 **macOS 原生桌面端（SwiftUI + `utun` 隧道引擎）** 打造。

---

## 核心特性

- **现代强加密协议（`FluxProto v1`）**：
  - **1-RTT Noise-IK 双向认证握手**：临时 + 静态 `X25519`（`ee / es / se / ss`）+ 256-bit `PSK` + `HKDF-SHA256`，具备前向保密（PFS）、抗 KCI 与单调时间戳防重放。
  - **防主动探测**：未认证的 UDP 扫描或探测包会被服务端 100% 静默丢弃，不回传任何字节。
  - **零分配硬件加速 AEAD**：默认 **AES-256-GCM**（Apple Silicon ARMv8 Crypto / x86_64 VAES 实测 `>2.5 GB/s, 0 allocs/op`），同时支持在客户端随时切换 **ChaCha20-Poly1305**；2048 包滑动窗口防重放 + 无感定时密钥轮换（每 10 分钟或 $2^{28}$ 包）。
  - **双模传输自动容灾**：默认 `智能自动` 优先 **UDP** 极速低延迟；当网络封锁或严重限速 UDP 时自动无缝切至 **TLS 1.3 TCP**（强制校验服务器证书 **SHA-256 SPKI Pin**，避免二次加密开销）。
- **高性能与稳定性**：
  - 服务端：**Linux Multi-Queue TUN** + **多核 `SO_REUSEPORT` UDP Workers** + 锁无关 RCU 会话表 + **BBR / FQ + 16MB 内核缓冲区**。
  - 客户端：**零拷贝 macOS `utun` 数据路径** + 双向 RFC 1624 增量校验和 TCP MSS 钳制（`MTU 1380`）+ 5 秒加密心跳测速 + Wi-Fi 切换自动刷新路由 + 崩溃后路由/DNS/IPv6 自动恢复。
- **macOS 原生桌面体验**：
  - 宝可梦精灵球能量核心动效开关、实时出口 IP 检测、平滑双曲线吞吐图表、状态栏快捷开关、支持全局快捷键 `⌘K` 一键连接/断开。

---

## 架构总览

```text
┌─────────────────────────────────────────┐        ┌──────────────────────────────────────────┐
│            macOS 桌面客户端              │        │        Linux VPS（Docker Host）          │
│                                         │        │                                          │
│  FluxVPN.app（SwiftUI + 顶部菜单栏）     │        │  flux-server（Go Multi-Queue TUN）       │
│        │  Unix IPC (/var/run/flux-vpnd) │        │   ├─ 多核 SO_REUSEPORT UDP  :4433        │
│        ▼                                │        │   ├─ TLS 1.3 TCP 备用通道   :4433        │
│  flux-vpnd（本地 LaunchDaemon + utun）   │◄──────►│   ├─ Linux TUN (flux0, 10.99.0.1/24)     │
│   ├─ 零拷贝 utun 收发管线                │  UDP   │   ├─ 独立 iptables FLUXVPN 规则链         │
│   ├─ 自动容灾：UDP ──► TLS 1.3          │  或    │   ├─ BBR + FQ + 16MB Socket 缓冲区        │
│   ├─ 路由 / DNS / IPv6 防泄漏与崩溃恢复  │ TLS1.3 │   └─ 健康检查接口 (127.0.0.1:9900)        │
│   └─ Wi-Fi 漫游感知 & 断线自动重连       │        │                                          │
└─────────────────────────────────────────┘        └──────────────────────────────────────────┘
```

---

## 一、VPS 服务端部署（Docker Compose）

支持任何带 `/dev/net/tun` 与 Docker Compose 的 Linux VPS（Ubuntu / Debian 等）：

```bash
git clone https://github.com/allenflux/flux-vpn.git /opt/flux-vpn
cd /opt/flux-vpn
chmod +x deploy/scripts/init-server.sh
sudo ./deploy/scripts/init-server.sh <你的VPS公网IP>
```

一键脚本会自动完成：
1. 写入并生效内核网络优化（[deploy/sysctl-tuning.conf](deploy/sysctl-tuning.conf)：BBR + FQ + 16MB 缓冲区 + IPv4 转发）。
2. 多阶段构建轻量 Alpine 镜像（[deploy/Dockerfile](deploy/Dockerfile)，约 16MB）。
3. 自动生成服务端/客户端 `X25519` 密钥对、256-bit `PSK`、Ed25519 TLS 1.3 证书与 SPKI Pin，并输出客户端配置文件：`/opt/flux-vpn/deploy/config/client-profile.json`。
4. 通过 `docker compose up -d` 启动服务端（`network_mode: host`、`NET_ADMIN`、`/dev/net/tun`、自动重启与健康检查）。

### 服务端常用维护命令

```bash
cd /opt/flux-vpn/deploy
docker compose ps                  # 查看容器健康状态
docker compose logs -f             # 查看实时握手与运行日志
docker compose restart             # 重启服务端
curl -s http://127.0.0.1:9900/healthz
```

> 请确保 VPS 云厂商安全组/防火墙已放行 **UDP `4433`** 和 **TCP `4433`**（可在 `deploy/.env` 中修改监听端口）。

---

## 二、macOS 桌面端安装与使用指南

### 环境要求
- macOS（Apple Silicon M 系列；如为 Intel Mac 请将构建脚本中 `GOARCH=arm64` 改为 `amd64`）
- **Go 1.24+**（自动工具链会拉取 `go.mod` 所需的 Go 1.26；未安装可执行：`brew install go`）
- **Xcode**（含 `xcodebuild` 命令行工具）

### 方式一：源码一键编译并安装到「应用程序」（推荐）

```bash
# 1. 拉取仓库
git clone https://github.com/allenflux/flux-vpn.git
cd flux-vpn

# 2. 编译 Go 隧道引擎 (flux-vpnd) + Release 版 macOS 客户端，并直接安装到 /Applications/FluxVPN.app
chmod +x scripts/build-macos-app.sh
./scripts/build-macos-app.sh --install

# 3. 启动桌面端
open /Applications/FluxVPN.app
```

> 仅编译不覆盖 `/Applications`：直接运行 `./scripts/build-macos-app.sh`，产物位于 `./dist/FluxVPN.app`，手动拖入「应用程序」文件夹即可。

### 方式二：将已打包的 `FluxVPN.app` 复制到另一台 Mac

1. 将构建好的 `FluxVPN.app` 拖入目标 Mac 的 `/Applications`（应用程序）目录。
2. 如通过网络下载/传输触发 macOS Gatekeeper 拦截，在终端执行一次解除隔离属性：
   ```bash
   xattr -dr com.apple.quarantine /Applications/FluxVPN.app
   ```
3. 双击打开 **FluxVPN**。

### 首次配置与连接步骤

1. **导入节点配置**：
   - 从 VPS 上获取 `/opt/flux-vpn/deploy/config/client-profile.json`：
     ```bash
     mkdir -p "$HOME/Library/Application Support/FluxVPN"
     scp root@<你的VPS_IP>:/opt/flux-vpn/deploy/config/client-profile.json \
       "$HOME/Library/Application Support/FluxVPN/profile.json"
     chmod 600 "$HOME/Library/Application Support/FluxVPN/profile.json"
     ```
   - 或者直接打开 **FluxVPN → 节点与安全**，点击 **「导入 JSON」** 或 **「粘贴配置」**。
2. **一次安装本地隧道引擎**：
   - 点击主界面顶部的 **「立即安装」**（或直接点击中间的精灵球按钮），输入一次 macOS 管理员密码即可完成 `/Library/LaunchDaemons/com.fluxa.flux-vpnd.plist` 安装。
   - 之后每次开关 VPN 均**免密秒连**，无需再次弹窗输入密码。
3. **开始使用**：
   - 点击主窗口精灵球、菜单栏盾牌图标，或按快捷键 **`⌘K`** 一键连接/断开。
   - 按 **`⌘R`** 可随时刷新当前公网出口 IP 与地区。
   - 在连接状态下也可直接点击 **「智能自动 / UDP / TLS 1.3」** 切换传输通道并自动重连。

### 卸载桌面端与后台服务

1. 打开 **FluxVPN → 节点与安全**，点击 **「卸载引擎」**（自动停止并删除 LaunchDaemon）。
2. 将 `/Applications/FluxVPN.app` 移到废纸篓即可。
3. 如需彻底删除本地配置文件：`rm -rf "$HOME/Library/Application Support/FluxVPN"`。

---

## 三、多设备接入（添加第二个客户端）

在 VPS 上为新设备生成一对新 X25519 密钥，将新公钥和独立虚拟 IP（如 `10.99.0.3`）追加到 `/opt/flux-vpn/deploy/config/server-config.json` 的 `peers` 数组中，然后执行：

```bash
cd /opt/flux-vpn/deploy && docker compose restart
```

---

## 四、测试与性能基准

```bash
cd core
# 运行协议、防重放、无感轮换、TCP MSS 钳制测试（含数据竞争检测）
go test -v -race ./...

# 运行零分配加解密性能基准
go test -bench=. -benchmem ./pkg/proto

# 运行真实 VPS 端到端全链路测试（UDP + TLS 1.3 + 防探测 + 实网穿透）
FLUX_LIVE_PROFILE="$HOME/Library/Application Support/FluxVPN/profile.json" go test -v -count=1 ./...
```

---

## 目录结构

- `core/` — Go 共享加密协议、TUN 驱动、UDP/TLS 1.3 传输、`flux-server`、`flux-vpnd`、`flux-keygen`
- `deploy/` — `Dockerfile`、`docker-compose.yml`、`.env.example`、`sysctl-tuning.conf`、`scripts/init-server.sh`
- `flux-vpn/` — macOS 原生 SwiftUI 客户端、宝可梦主题图标与菜单栏应用
- `scripts/` — `build-macos-app.sh` 一键构建与安装脚本
