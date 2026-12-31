# FluxVPN

高性能、双模加密个人 VPN —— 专为 **Linux VPS（Docker Compose 部署）** 与 **macOS 原生桌面端（SwiftUI + `utun` 隧道引擎）** 打造，支持 **GitHub Releases 直接下载 DMG 安装** 与 **多设备共享同一份配置同时在线**。

---

## 核心特性

- **现代强加密协议（`FluxProto v1`）**：
  - **1-RTT Noise-IK 双向认证握手**：临时 + 静态 `X25519`（`ee / es / se / ss`）+ 256-bit `PSK` + `HKDF-SHA256`，具备前向保密（PFS）、抗 KCI 与基于临时公钥缓存的防重放保护。
  - **防主动探测**：未认证的 UDP 扫描或探测包会被服务端 100% 静默丢弃，不回传任何字节。
  - **零分配硬件加速 AEAD**：默认 **AES-256-GCM**（Apple Silicon ARMv8 Crypto / x86_64 VAES 实测 `>2.5 GB/s, 0 allocs/op`），同时支持随时切换 **ChaCha20-Poly1305**；2048 包滑动窗口防重放 + 无感定时密钥轮换（每 10 分钟或 $2^{28}$ 包）。
  - **双模传输自动容灾**：默认 `智能自动` 优先 **UDP** 极速低延迟；当网络封锁或严重限速 UDP 时自动无缝切至 **TLS 1.3 TCP**（强制校验服务器证书 **SHA-256 SPKI Pin**，避免二次加密开销）。
- **原生多设备并发（同配置不互踢）**：
  - 服务端内置动态 IP 地址池（`IPPool`）：**多台设备可以直接导入同一份 `client-profile.json` 同时在线**，服务端自动为每个会话动态分配独立虚拟 IP（默认 `/24` 支持 253 台并发，改为 `/16` 支持 65,533 台），互不冲突、互不踢下线。
- **高性能与稳定性**：
  - 服务端：**Linux Multi-Queue TUN** + **多核 `SO_REUSEPORT` UDP Workers** + 锁无关 RCU 会话表 + **BBR / FQ + 16MB 内核缓冲区**。
  - 客户端：**零拷贝 macOS `utun` 数据路径** + 双向 RFC 1624 增量校验和 TCP MSS 钳制（`MTU 1380`）+ 5 秒加密心跳测速 + Wi-Fi 切换自动刷新路由 + 崩溃后路由/DNS/IPv6 自动恢复。
- **macOS 原生桌面体验**：
  - 宝可梦精灵球能量核心动效开关、实时出口 IP 检测、平滑双曲线吞吐图表、状态栏快捷开关、全局快捷键 `⌘K` 一键连接/断开。

---

## 一、macOS 桌面端下载与安装（开箱即用）

### 方式一：直接下载 DMG 安装（推荐，无需 Xcode / Go）

> 支持 **macOS 14.0 (Sonoma) 及以上** Apple Silicon（M1 / M2 / M3 / M4 / M5）芯片。

1. 前往本仓库的 **[Releases 页面](https://github.com/allenflux/flux-vpn/releases/latest)**，下载最新的 **`FluxVPN-v1.0.0-macOS-arm64.dmg`**。
2. 双击打开 DMG，将 **`FluxVPN.app`** 拖入右侧 **`Applications`（应用程序）** 文件夹。
3. 由于开源版本采用 Ad-hoc 本地签名（未经过 Apple 公证），首次运行前在终端执行一次解除下载隔离属性：
   ```bash
   xattr -dr com.apple.quarantine /Applications/FluxVPN.app
   ```
4. 打开 **FluxVPN**：
   - 在 **「节点与安全」** 页面点击 **「导入 JSON」** 或 **「粘贴配置」**，导入服务器生成的 `client-profile.json`（同一份配置文件可直接发给多台 Mac 同时使用）。
   - 点击顶部提示栏的 **「立即安装」**（或直接点击中间的精灵球按钮），输入一次 macOS 管理员密码安装本地 `flux-vpnd` 隧道引擎；**之后日常连接与断开完全免密秒连**。
   - 点击精灵球、顶部菜单栏图标或按 **`⌘K`** 即可一键开启全局加密隧道；按 **`⌘R`** 可随时检测当前出口 IP。

### 方式二：从源码一键编译并安装

环境要求：macOS 14+、**Go 1.24+**（自动工具链会拉取 `go.mod` 所需的 Go 1.26，可通过 `brew install go` 安装）、**Xcode**。

```bash
git clone https://github.com/allenflux/flux-vpn.git
cd flux-vpn
chmod +x scripts/build-macos-app.sh

# 编译并直接安装到 /Applications/FluxVPN.app
./scripts/build-macos-app.sh --install
open /Applications/FluxVPN.app
```

> **进阶（私下分发免导入版 DMG）**：如果你希望把自己的服务器配置预置进安装包，方便朋友/团队拖入应用程序后**零导入直接连接**，可在本地运行（不会修改或提交任何 Git 文件）：
> ```bash
> ./scripts/build-macos-app.sh --dmg --embed-profile /path/to/client-profile.json
> ```
> 生成的专属安装包位于 `dist/FluxVPN-v1.0.0-macOS-arm64.dmg`，**请仅私下分享，切勿上传至公开仓库**。

### 卸载桌面端

1. 打开 **FluxVPN → 节点与安全**，点击 **「卸载引擎」**。
2. 将 `/Applications/FluxVPN.app` 移到废纸篓；如需清除配置可执行 `rm -rf "$HOME/Library/Application Support/FluxVPN"`。

---

## 二、VPS 服务端部署（Docker Compose）

支持任何带 `/dev/net/tun` 与 Docker Compose 的 Linux VPS（Ubuntu / Debian 等）：

```bash
git clone https://github.com/allenflux/flux-vpn.git /opt/flux-vpn
cd /opt/flux-vpn
chmod +x deploy/scripts/init-server.sh
sudo ./deploy/scripts/init-server.sh <你的VPS公网IP>
```

一键脚本会自动完成：
1. 应用高性能内核参数（[deploy/sysctl-tuning.conf](deploy/sysctl-tuning.conf)：BBR + FQ + 16MB 缓冲区 + IPv4 转发）。
2. 多阶段构建轻量 Alpine 镜像（[deploy/Dockerfile](deploy/Dockerfile)，约 16MB）。
3. 生成服务端/客户端 `X25519` 密钥对、256-bit `PSK`、Ed25519 TLS 1.3 证书与 SPKI Pin，并在 `/opt/flux-vpn/deploy/config/client-profile.json` 输出客户端配置。
4. 通过 `docker compose up -d` 启动服务端（`network_mode: host`、`NET_ADMIN`、`/dev/net/tun`、健康检查与自动重启）。

> 请确保 VPS 防火墙/安全组放行 **UDP `4433`** 和 **TCP `4433`**（可在 `deploy/.env` 中自定义端口）。

### 服务端常用维护命令

```bash
cd /opt/flux-vpn/deploy
docker compose ps                  # 查看容器健康状态
docker compose logs -f             # 查看实时连接日志
docker compose restart             # 重启服务端
curl -s http://127.0.0.1:9900/healthz
```

---

## 三、多设备接入说明

### 1. 默认开箱即用：共享同一份 `client-profile.json`
- **无需修改服务端配置**！直接把同一份 `client-profile.json` 导入多台设备即可**同时在线使用**。
- 服务端会自动为每个并发会话动态分配独立虚拟 IP（如 `10.99.0.2`、`10.99.0.3`、`10.99.0.4`…），每个会话拥有独立的临时 X25519 密钥与防重放窗口，**完全互不干扰、不会互踢**。
- 默认 `10.99.0.1/24` 支持 **253 台设备同时在线**；若需更大容量，可将 `server-config.json` 中的 `server_cidr` 改为 `10.99.0.1/16`（支持 **65,533 台并发**）并执行 `docker compose restart`。

### 2. 可选：为不同成员分配独立密钥（便于单独吊销）
如果你希望未来可以单独吊销某个人的访问权限，只需在服务端 `server-config.json` 的 `peers` 数组中为该成员追加一条独立 `public_key` 记录并 `docker compose restart` 即可（`ip` 字段可留空由地址池自动分配）。

---

## 四、测试与性能基准

```bash
cd core
# 单元测试（握手、防重放、无感轮换、TCP MSS 钳制、多设备 IP 池，含 -race 检测）
go test -v -race ./...

# 零分配加解密吞吐基准
go test -bench=. -benchmem ./pkg/proto

# 真实 VPS 端到端全链路测试（防探测 + UDP + TLS 1.3 + 3 设备同配置并发实网穿透）
FLUX_LIVE_PROFILE="$HOME/Library/Application Support/FluxVPN/profile.json" go test -v -count=1 ./...
```

---

## 目录结构

- `core/` — Go 共享加密协议、动态 IP 池、TUN 驱动、UDP/TLS 1.3 传输、`flux-server`、`flux-vpnd`、`flux-keygen`
- `deploy/` — `Dockerfile`、`docker-compose.yml`、`.env.example`、`sysctl-tuning.conf`、`scripts/init-server.sh`
- `flux-vpn/` — macOS 原生 SwiftUI 客户端、宝可梦主题图标与菜单栏应用
- `scripts/` — `build-macos-app.sh` 一键构建、安装与 DMG 打包脚本
