# pi-docker

在 Docker 中运行的 [Pi coding agent](https://pi.dev) 镜像，预装 Matrix/Element 桥接
[pi-courier](https://github.com/Hi-Barry/pi-courier) 以及 pi-web-access、pi-hindsight、
pi-open-tui、pi-rename 四个 Pi 扩展。

镜像由 **GitHub Actions** 构建并发布到 GitHub Container Registry（GHCR），同时支持
`linux/amd64` 与 `linux/arm64`，不需要在本地（尤其 rpi4b）消耗算力构建。

## 镜像

```bash
docker pull ghcr.io/mrleecha/pi-docker:latest
```

- Registry：`ghcr.io/mrleecha/pi-docker`
- 平台：`linux/amd64`、`linux/arm64`
- Tags：
  - `latest` / `main`：默认分支最新构建
  - `sha-<short>`：对应某次提交的构建

## 镜像内容

- Base：`node:26-trixie-slim`（Node.js 26 + Debian 13 trixie）
- `@earendil-works/pi-coding-agent`（latest）
- `pi-courier`（latest，含 Matrix E2EE 原生库）
- Pi 扩展：`pi-web-access`、`pi-hindsight`、`pi-open-tui`、`pi-rename`
- 非 root 用户 `node`（UID/GID 1000）运行，默认命令为 `pi`

## 准备持久化 home

建议整个容器 home 使用宿主机上的专用目录：

```bash
sudo install -d -o 1000 -g 1000 -m 0750 /srv/pi/home
```

这样 `.pi`、`.config`、`.local`、`.hindsight` 以及未来扩展产生的所有 `~/...`
运行时文件都会持久化在 `/srv/pi/home`。**不要**挂载宿主机真实的 `$HOME`。

## 运行

### 交互式 pi

```bash
docker run --rm -it --name pi \
  --env-file .env \
  -v /srv/pi/home:/home/node \
  -v "$PWD:/workspace" \
  ghcr.io/mrleecha/pi-docker:latest
```

`--env-file .env` 可选，用于传入 provider API key 等环境变量；也可以首次进入
容器后在 pi 里执行 `/login`，凭据会保存到 `/srv/pi/home`。

### Matrix / Element 桥接（pi-courier）

首次配置：

```bash
docker run --rm -it \
  -v /srv/pi/home:/home/node \
  ghcr.io/mrleecha/pi-docker:latest pi-courier setup
```

后台常驻运行：

```bash
docker run -d --name pi-matrix --restart unless-stopped \
  --env-file pi-courier.env \
  -v /srv/pi/home:/home/node \
  ghcr.io/mrleecha/pi-docker:latest pi-courier run
```

pi-courier 的配置和状态保存在 `/srv/pi/home` 下的：

- `.config/pi-courier/`
- `.local/share/pi-courier/`（Matrix 存储、加密库、附件）
- `.local/state/pi-courier/`（审计、队列快照、日志）

## 首次启动与 seed 行为

镜像中烘焙的 Pi 配置与四个扩展位于 `/opt/pi/seed/agent`（在 `/home/node` 之外，
不会被 home bind mount 遮住）。entrypoint 启动时检查 `/home/node/.pi/agent`：

- `settings.json` 不存在 → 从 seed 复制
- `npm/` 不存在 → 从 seed 复制（约 79MB）
- 已存在的文件不会被覆盖；之后以宿主机上的 `/srv/pi/home` 为准
- entrypoint 不会触碰 `.config`、`.local`、`.hindsight` 等其他目录

如果挂载目录对 UID 1000 不可写，entrypoint 会打印权限提示并以非零状态退出。

## 更新

镜像本身由 CI 管理：push 到 `main`、手动 `workflow_dispatch`，以及每周一次的定时
重建（以跟上 latest 的 pi、pi-courier 和扩展版本）。

已有 home 中的 Pi 扩展可以这样更新：

```bash
docker run --rm \
  -v /srv/pi/home:/home/node \
  ghcr.io/mrleecha/pi-docker:latest pi update --extensions
```

宿主机 home 挂载是权威配置源，重建镜像不会覆盖它。

## 本地构建（可选）

通常不需要（CI 已生成多架构镜像）。如需在非 rpi 的开发机上调试：

```bash
docker build -t hyscom/pi .
```

## 仓库文件

- `Dockerfile`：镜像定义
- `docker-entrypoint.sh`：首次启动 seed 逻辑
- `.github/workflows/build.yml`：多架构构建并推送 GHCR
