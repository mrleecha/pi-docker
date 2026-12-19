# pi-docker

在 Docker 中运行的 [Pi coding agent](https://pi.dev) 镜像，内置
[Herdr TUI](https://herdr.dev/tui/)、OpenSSH、GitHub CLI (`gh`) 和常用工具；
Tailscale 以 **userspace sidecar** 方式接入 tailnet，不需要 TUN 设备或 `NET_ADMIN`。

镜像由 **GitHub Actions** 构建并发布到 GitHub Container Registry（GHCR），同时支持
`linux/amd64` 与 `linux/arm64`，不需要在本地机器上消耗算力构建。

## 镜像内容

- Base：`node:26-trixie-slim`（Node.js 26 + Debian 13 trixie）
- `@earendil-works/pi-coding-agent`（latest）
- **Herdr TUI**（latest，checksum 校验）
- **OpenSSH server**：以普通用户 `node` 运行，监听 2222，仅公钥登录
- **supervisord**：以 `node` 运行（PID 1），管理 sshd；Herdr server 按需启动
- **GitHub CLI** `gh`
- Pi 扩展：`pi-web-access`、`pi-hindsight`、`pi-open-tui`、`pi-rename`
- 工具：`wget`、`ffmpeg`、`gettext`、`gh`、`git`、`jq`、`ripgrep`、
  `curl`、`python3`、`procps`
- 系统字体（`/usr/share/fonts/truetype`）：**Helix Mono**（monospace 首选）、
  **Maple Mono NF CN**（次选/CJK fallback），fontconfig 优先级已写入
  `/etc/fonts/conf.d/99-pi-fonts.conf`
- **整个容器运行时不使用 root**：所有进程都以 `node`（UID/GID 1000）运行；
  镜像内不安装 `sudo`

pi-courier 不包含在此镜像中；Matrix/Element 桥接请使用
[pi-courier 官方 Docker 部署](https://github.com/Hi-Barry/pi-courier/tree/main/deploy/docker)。

## 架构

```text
Tailscale sidecar (userspace, network_mode: bridge)
  ├─ 加入 Tailscale/Headscale tailnet
  └─ tailscale serve --tcp=2222 → tcp://127.0.0.1:2222
          │  (pi 容器共享 sidecar 的 network namespace)
          ▼
pi 容器 (所有进程均为 node, /srv/pi/home → /home/node)
  ├─ supervisord   : PID 1, node
  ├─ sshd          : node, 仅 node 公钥登录，监听 :2222
  ├─ Herdr TUI     : 首次 SSH/Herdr 连接时自动启动 background server
  ├─ Pi            : 在 Herdr pane 中运行
  └─ /srv/pi/home  : .pi / .config / .local / .ssh / 其他所有运行时状态
```

- Tailscale sidecar 和 pi 容器通过 `network_mode: service:tailscale` 共享网络命名空间；
  实际网络是 Docker 默认 `bridge`
- 不需要发布任何宿主机端口；远程通过 tailnet 的 `2222` 端口走 SSH
- Tailscale 使用 userspace mode（`TS_USERSPACE=true`）：不需要 `/dev/net/tun`、
  `NET_ADMIN`、`NET_RAW`
- Herdr server 不预先启动：第一次有 `herdr` / `herdr --remote` 连接时自动启动；
  容器常驻由 supervisord + sshd 保证
- sshd 以非 root 运行，因此只能以同一个 UID（`node`）登录，不能切换用户，
  也不使用 OpenSSH 特权分离；这对单用户专用容器是可接受的取舍

## 关于 root / sudo

这个镜像默认**不安装 sudo**，运行时不启动任何 root 进程。`node` 用户在容器内已经拥有：

- 自己的 home `/home/node`（宿主机 `/srv/pi/home`）
- 工作区与 Pi/Herdr/扩展的完整操作权限
- 通过 `gh`、`git`、`npm`、`pi install` 在用户态安装/配置工具

如果以后确实需要新的系统级软件包或系统配置，推荐直接修改 `Dockerfile` 并让 CI 重建镜像，
而不是在运行中的容器里提权。只有在明确需要容器内 root 调试时，才用
`docker exec -u root` 临时操作（仍然受容器边界限制）。

## 准备宿主机目录

```bash
sudo install -d -o 1000 -g 1000 -m 0750 /srv/pi/home
```

`/srv/pi/home` 会被挂载到容器的 `/home/node`，所以 `.pi`、`.config`、`.local`、`.ssh`
以及未来扩展产生的 `~/...` 状态都会持久化。**不要**挂载宿主机真实的 `$HOME`。
目录必须对 UID 1000 可写；否则 entrypoint 会直接报错退出。

## 首次启动

1. 准备 `.env`：

```bash
cp .env.example .env
# 编辑 .env（示例值请替换成你自己的）：
#   TS_LOGIN_SERVER=https://headscale.example.com
#   TS_HOSTNAME=pi-herdr
#   TS_AUTHKEY=<Tailscale/Headscale preauth key>
#   SSH_AUTHORIZED_KEYS="ssh-ed25519 AAAA... you@host"
#   PI_HOME=/srv/pi/home
```

`SSH_AUTHORIZED_KEYS` 也可以不设，改为直接把公钥写入
`/srv/pi/home/.ssh/authorized_keys`（目录 700、文件 600、归属 UID 1000）。

2. 启动：

```bash
docker compose up -d
```

3. 验证 Tailscale：

```bash
docker compose exec tailscale tailscale status
docker compose exec tailscale tailscale serve status
```

首次成功加入 tailnet 后，建议从 `.env` 移除 `TS_AUTHKEY` 并重新 `docker compose up -d`；
sidecar 的 `TS_AUTH_ONCE=true` 会复用 `/var/lib/tailscale` 中已保存的身份。

> 说明：较旧的 Headscale 版本不支持节点 HTTPS 证书，但 **raw TCP serve 可用且不需要证书**；
> sidecar 的 entrypoint 会写死执行 `tailscale serve --bg --tcp=2222 127.0.0.1:2222`，
> 将 tailnet 的 2222 端口转发到共享网络命名空间里的 sshd 2222 端口，不依赖 HTTPS/TLS 终止。
> 你的控制面需要启用 MagicDNS（例如 base domain 为 `tailnet.example.com`），
> 客户端需能解析 `<TS_HOSTNAME>.tailnet.example.com`。

## 连接并打开 Herdr

客户端 `~/.ssh/config`：

```sshconfig
Host pi-herdr
  HostName pi-herdr.tailnet.example.com
  Port 2222
  User node
  IdentityFile ~/.ssh/id_ed25519
```

测试：

```bash
ssh pi-herdr
```

交互式 SSH 登录默认进入 `/workspace`，并自动进入 Herdr TUI（`/etc/bash.bashrc` 中为
`node` 用户设置）。
也可以直接使用 Herdr 远程机器：

```bash
herdr machine add pi-herdr --label pi-herdr
herdr --remote pi-herdr
```

Herdr server 会在第一次连接时自动启动；断开会话后它和 pane 继续运行。在 Herdr pane 中
运行 `pi` 即可：

```bash
pi
```

首次使用在 `pi` 里执行 `/login` 配置模型 provider；凭据和会话都保存在
`/srv/pi/home/.pi/agent`。如需传入环境变量，可给 compose 的 `pi` 服务加 `environment:`
或 `env_file:`。

非交互的 pi 命令（容器默认用户已经是 `node`）：

```bash
docker exec -it <pi-container> pi
```

supervisord 当前管理 `sshd`；状态查看：

```bash
docker exec <pi-container> supervisorctl -c /etc/supervisord.conf status
```

GitHub CLI 已预装，进入容器后可执行 `gh auth login`，凭据保存在 `/home/node/.config/gh`。

## Herdr 状态与容器重启

- Herdr 配置/状态：`/home/node/.config/herdr`、`/home/node/.local/state/herdr`（随 home 持久化）
- entrypoint 每次启动会清理 `/home/node/.config/herdr/*.sock` 残留 socket
- entrypoint 会运行 `herdr integration install pi`，把 Pi 的 agent 状态上报/resume 扩展写入
  `/home/node/.pi/agent/extensions/herdr-agent-state.ts`
- 容器重启会终止正在运行的进程；Pi/Herdr 的文件状态保留在 `/srv/pi/home`

## 更新

镜像由 CI 管理：push 到 `main`（Dockerfile/entrypoint/sshd_config/supervisord.conf/
fonts.conf/workflow 变更时）、手动 `workflow_dispatch`，以及每周定时重建。

已有 home 中的 Pi 扩展更新：

```bash
docker run --rm \
  -v /srv/pi/home:/home/node \
  ghcr.io/mrleecha/pi-docker:latest pi update --extensions
```

## 安全注意

- 通过 tailnet 暴露的只有端口 `2222` → 容器 `sshd:2222`；建议在 ACL 中限制只有
  管理设备可访问
- sshd 只允许 `node` 用户公钥认证，禁用密码和 root 登录
- 容器内无 root 进程、无 sudo；所有运行文件均为 `node` 所有
- SSH host key 在 `/srv/pi/home/.ssh`（node 所有），与 Pi agent 同 UID；
  这是非 root sshd 的固有权衡
- Tailscale 认证/state 保存在 sidecar 的独立卷里，pi agent（`node` 用户）无法读写
- userspace Tailscale 不提供透明 tailnet 路由：pi 进程出站仍走 Docker 默认 bridge；
  如需访问 tailnet-only 服务，可给 pi 配置 SOCKS5/HTTP 代理
  （sidecar 增加 `TS_SOCKS5_SERVER=127.0.0.1:1055` 并在 pi 中设置代理环境变量），
  或改用 TUN sidecar
- `/srv/pi/home` 中的 SSH host key、Pi auth、Herdr state 都按敏感数据保护

## 本地构建（可选）

通常不需要（CI 已生成多架构镜像）。如需在开发机上调试：

```bash
docker build -t pi-docker .
```

## 仓库文件

- `Dockerfile`：镜像定义（含系统字体安装）
- `fonts.conf`：fontconfig monospace 偏好（Helix Mono → Maple Mono NF CN）
- `docker-entrypoint.sh`：home seed、SSH key、Herdr Pi integration
- `sshd_config`：OpenSSH 配置（非 root、2222 端口、仅公钥、`node` 用户）
- `supervisord.conf`：PID 1 监管 sshd（node 用户）
- `compose.yaml` + `tailscale-entrypoint.sh`：Tailscale userspace sidecar 与 Pi 容器
- `.env.example`：环境变量样例（示例域名请替换）
- `.github/workflows/build.yml`：多架构构建并推送 GHCR
