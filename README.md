
# Snell Server Docker Image

支持 Snell 的 Docker 镜像，自动适配不同版本的配置格式。

## 支持平台

`linux/amd64` | `linux/386` | `linux/arm64` | `linux/arm/v7`

每个 Snell 版本只发布其上游提供二进制的平台；例如 v6.0.0rc2 保留 amd64、386、arm64，没有 arm/v7 包。

## 基础镜像

运行阶段使用官方 `alpine:latest`；GitHub 构建设置 `pull: true`，每次实际构建都拉取当时最新正式版，不使用 `edge`。每天北京时间 03:00 定时检测官方版本：发现没有成功构建记录的新版本时，自动执行脚本校验、候选镜像构建和实际产物验收，全部通过后才发布正式标签；已有版本不重复构建。普通代码推送与 Alpine 更新不触发构建；维护者仍可手动指定版本，并用 `force` 重建已有版本。

同一次多阶段构建从 `debian:bookworm-slim` 提取同架构的 `libc6`、`libstdc++6`、`libgcc-s1`，包含 glibc 加载器和版权文件。Alpine 工具继续使用 musl，Snell 使用这套同源运行库，不依赖 `gcompat` 或社区 glibc 镜像。来源和包版本分别保存在 `/glibc-source.txt`、`/glibc-packages.txt`。

Snell 二进制不做补丁或功能裁剪；原入口脚本、配置项、非 root 运行、配置挂载和停止信号行为保留。v3 TLS、v5 QUIC、v6 转发能力仍由原版二进制提供；暂缓对应互通测试及长期稳定性/性能测试，不代表删除这些功能。

## 快速开始

### 基础运行（自动生成随机 PSK 和端口）

```bash
docker run -d \
  --name snell \
  --restart always \
  --network host \
  -e LISTEN=20000 \
  ghcr.io/cary17/snell:latest
```

### 指定端口和密码

```bash
docker run -d \
  --name snell \
  --restart always \
  --network host \
  -e LISTEN=20000 \
  -e PSK=your_password_16 \
  ghcr.io/cary17/snell:latest
```

## Docker Compose

```yaml
services:
  snell:
    image: ghcr.io/cary17/snell:latest
    container_name: snell
    restart: always
    network_mode: host
    environment:
      - LISTEN=20000          # 监听端口
      - PSK=your_password_16  # 密钥（不设置则随机生成）
```

如果容器中还有可能遗留孤儿进程的辅助任务，可在 Compose 服务中设置 `init: true`，或在 `docker run` 时加 `--init`，由 Docker 回收这些进程。

## 本地构建

构建会优先使用仓库 `Version/` 中的固定二进制包；仅当目标版本和架构的 ZIP 不存在时，才从 Snell 官方 HTTPS 地址下载：

```bash
docker build --pull \
  --build-arg SNELL_VERSION=v5.0.1 \
  -t snell:v5.0.1 .
```

仓库包路径需匹配 `Version/vX.Y.Z/snell-server-vX.Y.Z-linux-ARCH.zip`。版本号以下载时的压缩包文件名及镜像 `/snell-version` 为准；二进制 `--version` 输出仅用于确认程序可执行，不参与版本判定。构建会验证 ZIP 可解压，并把实际使用文件的 SHA-256 写入镜像 `/snell-archive-sha256`；发布工作流还会按平台写入 `.build-records/版本.txt`。SHA-256 仅用于来源记录，不作为需要人工同步的构建门禁，也不等同于上游签名验证。

仓库每天北京时间 03:00 同步官网正式版二进制。官网发布说明列出的包优先下载，下载失败才使用仓库中同版本、同架构的包；未列出的历史包直接使用仓库已有的包。同一版本的包全部通过 ZIP 完整性和 ELF 架构检查后才更新 `Version/vX.Y.Z/`。缺少可回退的仓库包，或选用的包未通过检查，都会使同步失败，不替换该版本的旧档。测试版不会同步到仓库。归档同步提交本身不触发镜像构建；每日版本检测若发现该新版本尚无成功构建记录，则自动进入校验、候选构建和发布流程。构建完成状态只记录在 `.build-records/版本.txt`，不再维护单独的版本列表。

## 环境变量

| 变量 | 说明 | 默认值 |
|------|------|--------|
| `LISTEN` | 监听地址/端口 | 随机端口 (10000-65535) |
| `PSK` | 预共享密钥 | 随机生成，必须为 16-180 字节；仅允许字母、数字和 `. _ + = / -` |
| `IPV6` | IPv6 配置（v3-v5 直接控制；v6+ 由 `DNS_IP_PREFERENCE` 统一决定） | v3-v5 默认 false |
| `DNS` | DNS 服务器列表，最多 256 字节 | 见下方说明 |
| `DNS_IP_PREFERENCE` | DNS/IP 偏好 (v6+) | `default` |
| `EGRESS_INTERFACE` | 出口网卡 (v5+) | - |
| `OBFS` | 混淆模式（仅 v3-v5；v6+ 使用 MODE） | - |
| `HOST` | 混淆域名（仅 v3-v5） | - |
| `LOGLEVEL` | 运行时日志等级，由入口脚本转换为 `snell-server -l` | 不设置 |

> **注意**：
> - v3-v5 直接使用 `IPV6`。
> - v6+ 使用 `prefer-ipv4`/`ipv4-only` 时统一生成 `ipv6 = false`，使用 `prefer-ipv6`/`ipv6-only` 时统一生成 `ipv6 = true`。
> - 如果 v6+ 的 `IPV6` 与 `DNS_IP_PREFERENCE` 冲突，`Snell.sh` 会在写入 `.env`/Compose 前提示两种处理方式：`1` 重新提交不冲突的两个值，或 `2` 由本项目按 `DNS_IP_PREFERENCE` 自动处理。
> - 整个冲突处理流程共用 30 秒总时限；超时或 EOF 默认采用方式 `2`。无效选择会在剩余时间内继续提示。选择 `1` 后，新值必须无冲突才会覆盖旧值。
> - 通过 `Snell.sh` 安装或重配时，最终值会持久写入 `/opt/snell/.env`。直接运行容器时，入口脚本不处理冲突，只输出警告并原样生成两个有效值；未定义环境变量会被丢弃，已定义配置项的非法值会警告并回退默认值或省略该可选项。
> - 如需强制保留指定的 `IPV6` 值，请将 `DNS_IP_PREFERENCE` 设为 `default` 或取消设置。

### DNS 默认值说明

未设置 `DNS` 或其值不合法时，容器首次生成配置会在约 4 秒的总预算内探测网络；用完预算时按离线情况回退：

| 网络探测结果 | DNS 默认值 |
|--------------|------------|
| 国内网络 | `119.29.29.29, 223.5.5.5`，如 IPv6 可用则追加 `2402:4e00::, 2400:3200::1` |
| 国际网络或无法判断 | `8.8.8.8, 1.1.1.1`，如 IPv6 可用则追加 `2001:4860:4860::8888, 2606:4700:4700::1111` |

`DNS_IP_PREFERENCE` 支持 `default`、`prefer-ipv4`、`prefer-ipv6`、`ipv4-only` 和 `ipv6-only`。v6+ 的明确偏好值会自动决定 `ipv6`；偏好为 `default` 或未设置时，才保留显式 `IPV6`，两者都未设置时不写入相关配置项。

### 日志等级

`LOGLEVEL` 是可选覆盖项；未设置时不传递 `-l`，Snell 使用自身默认等级，服务仍可正常启动。

实测 v3.0.1 至 v6.0.0rc 均支持以下区分大小写的等级：

`trace`、`verbose`、`info`、`notify`、`warning`、`error`

Docker 示例：

```yaml
environment:
  - LOGLEVEL=info
```

设置 `LOGLEVEL` 时只作为启动参数传给 `snell-server -l`，不是 Snell 的 `snell.conf` 配置项。不要写入 `log = ...`。

## LISTEN 格式示例

| 写法 | 说明 | 实际生成配置 |
|------|------|-------------|
| `20000` | 自动生成 IPv4+IPv6 | v3/v4/v5: `:::20000`<br>v6+: `0.0.0.0:20000, [::]:20000` |
| `20000, 20001` | 多端口 (仅 v6+) | v3/v4/v5: `:::20000`<br>v6+: `0.0.0.0:20000, [::]:20000, 0.0.0.0:20001, [::]:20001` |
| `0.0.0.0:20000` | 仅 IPv4 | `0.0.0.0:20000` |
| `[::]:20000` | 仅 IPv6 | `[::]:20000` |
| `:::20000` | 双栈简写 | `:::20000` |

## 版本差异

| 版本 | LISTEN 生成格式 | 多端口 | ipv6 配置项 | OBFS/HOST | DNS_IP_PREFERENCE |
|------|----------------|--------|-------------|-----------|-------------------|
| v3 | `:::端口` | ❌ | ✅ | ✅ | ❌ |
| v4-v5 | `:::端口` | ❌ | ✅ | ✅ | ❌ |
| v6+ | `0.0.0.0:端口, [::]:端口` | ✅ | ✅ (由 DNS_IP_PREFERENCE 统一决定) | ❌ | ✅ |

> **说明**：v3/v4/v5 均使用 `:::端口` 格式实现双栈监听；v6+ 使用 `0.0.0.0:端口, [::]:端口` 格式，更清晰且支持多端口。

### Alpine / musl 系统

官方 Snell 原生二进制不支持当前 Alpine/musl 运行环境。安装脚本选择“原生二进制”时会提示是否改用 Docker：

- 选择“是”：沿用已填写的版本和配置，继续选择 Docker 网络模式及镜像仓库后安装。
- 选择“否”：取消安装，不下载二进制、不写入原生配置、不创建服务。

不建议通过第三方源在 Alpine 上额外安装 glibc 来强行运行官方二进制；请使用 Docker，或改用 Debian、Ubuntu、Rocky Linux 等 glibc 发行版。

上述限制针对 Alpine **宿主机的原生安装**。本仓库 Docker 镜像自带 glibc/C++ 运行库，因此容器使用 Alpine 不改变安装器的原生安装限制和 Docker 回退策略。

## 安装脚本

普通用户直接运行进入 TUI：

```bash
bash Snell.sh
```

AI agent 不需要读取完整脚本，先读取仓库根目录的 [`AGENT.md`](AGENT.md)，或执行：

```bash
bash Snell.sh --agent-help
```

Agent 可以省略配置文件，直接通过参数或标准输入提供配置；安装前建议先使用 `--dry-run`。安装脚本支持源码二进制和 Docker Compose 两种方式，并会按所选方式自动检查并安装所需依赖。

`--dry-run` 仅支持安装和重配置；更新、卸载、启停等操作带此参数时会报错退出，不执行操作。

- 原生安装：Snell 配置写入 `/etc/snell/snell.conf`；日志等级单独保存并写入 systemd/OpenRC 的启动参数，修改后重启服务。成功安装将归档精确版本保存到 `/var/lib/snell/native-version`，版本识别及更新优先使用该记录，而非可能滞后的二进制 banner；旧安装没有记录时兼容 banner 回退，未解析到版本时版本识别返回失败。失败更新或已有安装重装失败时恢复旧二进制并保留旧版本记录，但不保证完整配置事务回滚。
- Docker 安装：配置写入 `/opt/snell/.env` 和 `/opt/snell/docker-compose.yml`；普通重启不创建新容器，修改配置或版本时先删除旧容器再重建。镜像以非 root `snell` 用户运行，只接受文档列出的配置环境变量。
- 持久化配置时，只挂载 `/snell/snell.conf` 单文件（支持只读），并确保 `snell` 用户能读取。挂载文件优先于环境变量，入口脚本不会修改它。不要挂载整个 `/snell`：旧镜像会从卷里启动旧程序。已有整目录挂载的部署，先备份 `snell.conf`，再改用单文件挂载；新镜像的程序和入口位于 `/usr/local/bin`，不再被 `/snell` 挂载遮蔽。
- PSK 必须为 16-180 字节，并且仅允许字母、数字和 `. _ + = / -`。

```text
支持的服务管理器：systemd、OpenRC
支持的包管理器：apt、dnf、yum、pacman、zypper、apk
```

## 镜像仓库

工作流先以 BuildKit 的无标签、按 digest 推送候选制品到 GHCR，以及已配置凭据时的 Docker Hub；同一候选 digest 在两个仓库分别核对。每个平台随后验证 Alpine/运行库来源、镜像内版本、原归档 SHA-256、非 root、启动、配置和正常停止；amd64 的 v3-v5 额外做普通/HTTP 混淆的 TCP、IPv6、UDP 与受支持的自定义 DNS 转发检查。候选摘要只用于定位验证对象，不能作为用户标签拉取。

所有验证通过后，发布脚本再次查询官网、校验输入及两个仓库的候选摘要，才以已验证 digest 写入完整版本标签；当前版本高于或等于同大版本已知最高版本时附加主版本标签（如 `v6`），仅全局官网最新版附加 `latest`。手动构建旧版本只发布完整版本。官方版本查询、输入或任一候选摘要检查失败时，零正式标签变化，也不记录成功构建。两个注册表之间不存在原子事务：推广开始后的网络写入故障可能使先完成的仓库已更新，但脚本会失败且不写成功记录，不会声称可自动回滚。

主版本标签（`v3`、`v4`、`v5`、`v6`）比较当前构建版本、`.build-records/` 中已成功发布的版本和 `Version/v*` 中仓库备份版本，不依赖官网是否仍提供该大版本。正式发布前，在仓库写入锁（writer-lock）内 fetch 默认分支，只读取最新构建记录并保留已测试源码及已验证制品；同大版本比较同时纳入实时官网版本，避免旧快照将 `vN` 回退到旧版。当前版本高于或等于同大版本已知最高版本时才更新 `vN`；相同基础版本下正式版高于测试版。手动工作流 **Repair Snell major tags** 从成功构建记录选出每个大版本最高版本，再读取注册表中对应具体版本 tag 的当前 digest；两个仓库全部预检通过后才回填 `vN`，不重建镜像、不改具体版本标签。

正式发布工作流由每日新版本检测或维护者手动触发，普通代码提交不自动构建；使用正式 `Dockerfile` 验证待发布版本的全部可用架构。各版本以官方压缩包文件名及镜像 `/snell-version` 为准；二进制内置 banner 可能滞后，仅验证 `--version` 命令可正常执行。

本轮不将 v3 TLS、v5 QUIC、v6 端到端转发、长期稳定性和性能作为验收门禁；这些项目属于测试延期，不是功能缺失。

```bash
# GHCR
docker pull ghcr.io/cary17/snell:latest
docker pull ghcr.io/cary17/snell:v6    # 大版本标签

# Docker Hub
docker pull cary17/snell:latest
docker pull cary17/snell:v6
```

## 查看配置

```bash
docker logs snell
```

输出示例（v6+）：
```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
[snell-server]
listen = 0.0.0.0:20000, [::]:20000
psk = your_password_16
dns = 8.8.8.8, 1.1.1.1, 2001:4860:4860::8888, 2606:4700:4700::1111
dns-ip-preference = prefer-ipv4
ipv6 = false
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

输出示例（v3/v4/v5）：
```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
[snell-server]
listen = :::20000
psk = your_password_16
ipv6 = false
dns = 8.8.8.8, 1.1.1.1
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

## 注意事项

- 未设置 `PSK` 时，随机密钥会显示在日志中，方便通过 `docker logs snell` 查看
- 多端口监听需要 v6+，低版本只使用第一个端口
- 如需桥接模式，请移除 `--network host`，同时映射 TCP 和 UDP：`-p 20000:20000/tcp -p 20000:20000/udp`；安装器生成的 Compose 也保留这两种映射，避免阻断 v5 QUIC 的 UDP 入口。
- 容器重启不会改变 `.env` 和 Compose 中的固定配置；修改配置或版本时会删除旧容器并按新配置重建。
- v6+ 冲突时提供 30 秒交互选择：重新提交无冲突参数，或按 `DNS_IP_PREFERENCE` 自动处理；超时默认自动处理
- v3/v4/v5 可通过 `IPV6=true/false` 控制是否启用 IPv6
- 使用 `:::端口` 格式同时监听 IPv4 和 IPv6
