# LogOps 日志分析与运维平台

> 一键交付：基于 Shell 与 Docker 的日志分析服务
>
> 《Unix与Linux系统》课程设计

## 1. 项目简介

LogOps 是一个面向网站访问日志的自动化分析与运维系统。
项目采用 Bash Shell、Docker、Docker Compose、
Nginx 和 PostgreSQL 实现日志处理、容器化部署、
数据持久化、可视化展示和自动化运维。

系统使用自行生成的模拟 Nginx 访问日志，
不采集真实用户隐私数据，不依赖外部在线业务服务。

**教室答辩**　打开 [Workbench 现场命令清单](DEFENSE.md)，从 `~/work` 克隆本仓库开始。
看板默认通过服务器 IP 直连，端口由 `.env` 中的 `WEB_PORT` 指定。
仅在老师允许访问的网络使用直连模式。页面与报表下载没有登录验证。

## 2. 功能清单

### 必做功能

| 模块 | 功能 |
| --- | --- |
| M1 | 环境检查、目录初始化、随机密码生成、幂等执行 |
| M2 | 日志统计、Markdown 报告、CSV 数据及错误明细 |
| M3 | Docker 容器化、非 root 运行及健康检查 |
| M4 | Compose 双容器编排、网络隔离与数据持久化 |
| M5 | 自动巡检、一键部署、失败回滚与定时任务 |

### 选做功能

- 多阶段镜像构建与镜像体积优化
- 容器日志归档与七天自动清理
- PostgreSQL 全量备份与恢复演练
- Web 可视化数据看板
- Makefile 统一命令封装

### 扩展功能

- 多日期模拟访问日志生成
- 每日自动分析与数据库入库
- 历史报告归档与最新日报防回退
- 自动容器故障检测与恢复
- 数据完整性校验与重复执行保护

## 3. 运行环境

课程要求的基础环境为 Ubuntu 22.04、
Docker 24 和 Docker Compose v2。

当前交付测试环境：

- Ubuntu 22.04
- Docker Engine 24.0.9
- Docker Compose 2.40.3
- Bash 5.1
- 2 vCPU
- 4 GB 内存规格
- 40 GB 磁盘

早期开发使用 Docker 29.1.3，当前服务器已切换到课程要求的
Docker 24.0.9。Docker 24 使用独立数据目录
`/var/lib/docker24-logops`，由 systemd 管理并随系统启动。
命令行程序位于 `/usr/local/bin/docker`，实际程序目录为
`/opt/docker-24.0.9`。日常继续使用 `docker` 和 `docker compose`。

还需具备 awk、sed、grep、openssl、curl、
ss、flock、cron 等工具。

使用 Makefile 时需要 GNU Make。

项目既可以运行在云服务器上，也可以运行在
满足上述依赖条件的本地 Linux 环境中。

`deploy.sh` 逐个检查 `nginx:1.31.8` 和 `postgres:16-alpine`。本机已有的镜像直接复用，
仅对缺少的镜像执行 `docker pull`。拉取使用 Ubuntu 自带的 `timeout`，每个镜像默认限时 120 秒。
如需调整，可在项目 `.env` 中设置 `LOGOPS_PULL_TIMEOUT=180`。原有配置文件无需更新。

## 4. 快速部署

### 从 GitHub 部署到老师的服务器

在阿里云 Workbench 登录本组账号，进入空的工作目录。已安装上述依赖且获准使用默认端口 8080 时，执行以下三条命令即可从源码部署。

```bash
git clone https://github.com/zhang304-song/logops.git
cd logops
time ./deploy.sh
```

脚本自动初始化、准备基础镜像、构建 Web 镜像、启动双服务、等待健康检查并生成日报和数据库记录。
如果老师分配了其他端口，在运行最后一条命令前执行 `./init.sh`，按下表修改 `.env`。
正式答辩需要展示各步骤，请按[现场清单](DEFENSE.md)的顺序操作。

| 参数 | 新部署默认值 | 用途 |
| --- | --- | --- |
| `WEB_BIND` | `0.0.0.0` | 发布到宿主机所有 IPv4 接口。仅本机或 SSH 转发时改为 `127.0.0.1` |
| `WEB_PORT` | `8080` | 浏览器访问的服务器端口，可按组更换 |
| `WEB_INTERNAL_PORT` | `8080` | 容器内 Nginx 监听端口，替换宿主机端口时保持不变 |

只发布 Web 端口。PostgreSQL 留在 Compose 网络。不要为演示修改服务器防火墙或安全组。

### 已克隆源码但镜像下载失败

脚本会在构建和切换服务前退出，已下载的镜像会保留。网络恢复后可直接重试 `./deploy.sh`。
也可通过 Workbench 将已校验的离线镜像包上传到 `~/work/`，在项目目录执行以下命令，无需重新克隆或解压镜像包。

```bash
docker load -i "$HOME/work/logops-images.tar.gz" && ./deploy.sh
```

### GitHub 不可用时从离线交付包部署

在已安装 Docker 24、Compose v2 和上述依赖的 Ubuntu 22.04
环境中，将交付目录放到本机，进入该目录后执行：

```bash
sha256sum -c SHA256SUMS
docker load -i logops-images.tar.gz
git clone logops-source.bundle logops
cd logops
./deploy.sh
```

新版 Git bundle 包含 HEAD，普通 clone 会自动检出代码。
如果使用 2026-11-26 早期导出的旧包，请显式指定分支：

```bash
git clone -b master logops-source.bundle logops
```

交付包同时提供 `logops-source.tar.gz`，可用
`tar -xzf logops-source.tar.gz` 解压源码。
离线展示 Git 提交记录时使用 bundle 克隆方式。已成功从 GitHub 克隆时跳过本节。

### 三条命令部署

进入克隆得到的 logops 项目目录。日常运行使用以下三条命令。
课堂演示按下方六步执行，仅在老师允许时安装定时任务，避免自动恢复影响故障演示。

```bash
./deploy.sh
./install_cron.sh
./check.sh
```

三条命令分别用于：

1. 初始化项目、构建镜像、启动服务并生成日报。
2. 安装自动巡检、每日分析、备份及清理任务。
3. 检查系统运行状态。

定时任务安装要求 Cron 正常运行，
服务器时区为 Asia/Shanghai。

### 浏览器访问

在教室浏览器打开 `http://服务器IP:8080/`。把“服务器IP”换为老师提供的可达地址，
端口使用实际的 `WEB_PORT`。不要把 `0.0.0.0`、Workbench 网址或服务器自检地址填入浏览器。
若老师提供统一的 Web 入口，按指定网址访问。

已有项目的 `./init.sh` 保留原 `.env`。要把本组原来的本机模式改为直连，确认
老师已限制访问来源，在原部署目录执行以下命令。更换端口时也可按此操作，先修改 `WEB_PORT`。

```bash
sed -i 's/^WEB_BIND=.*/WEB_BIND=0.0.0.0/' .env
docker compose config -q && docker compose up -d --no-build --pull never --no-deps --wait web
docker compose ps
./check.sh
```

备用方案为 `WEB_BIND=127.0.0.1` 配合 SSH 本地端口转发。切换方式、检查命令及
教室电脑上的 PowerShell 命令见[现场清单](DEFENSE.md#ssh)。

### 现场演示顺序

提前检查依赖，网络受限时可预先导入基础镜像。按任务书规定的六步进行演示：

1. 运行 `git --no-pager log --reverse --oneline`、`ls -la`，展示开发历史、项目结构和部署命令。
2. 连续执行两次 `./init.sh`，确认第二次提示已存在并跳过。
3. 执行以下命令生成十万行固定样例日志并分析，打开两份输出核对指标。

   ```bash
   ./generate_logs.sh
   ./analyze.sh --log data/logs/access.log --top 10 --out out/baseline
   ```

4. 执行 `./deploy.sh`，等待 healthy 后打开页面。默认看板展示前一天的
   每日日志，固定十万行实验报告位于 `out/baseline/`，核对时使用对应输入。
5. 执行 `docker compose stop web` 后立即运行 `./check.sh; echo $?`，
   展示退出码 1 和 `out/alert.log`，随后用 `./recover.sh` 恢复服务。
   每五分钟的自动恢复任务也会启动故障容器，演示时应连续完成这一步。
6. 用 `docker inspect` 查看 Web 和 DB 的 Mounts，重启本组双服务，
   比较文件校验值和数据库业务快照。完整命令见[现场清单](DEFENSE.md)。

### 重新生成交付包

提交最终代码到 Git 后执行 `./export.sh`。脚本导出已提交源码、
可直接克隆的 Git bundle、基础镜像、当前 Web 镜像和校验文件。
输出目录默认位于项目同级，文件名含导出时间。

```bash
./export.sh
# 也可指定一个尚不存在的目录
./export.sh --out /home/ecs-user/logops-delivery-final
```

交付包只包含公开源码和镜像。实际 `.env`、数据库内容和运行日志
保存在服务器及个人维护备份中。源码包通过 `git archive` 生成，
Git bundle 导出当前分支及其提交历史。

## 5. 项目目录结构

```text
logops/
├── init.sh
├── generate_logs.sh
├── analyze.sh
├── import_report.sh
├── daily_report.sh
├── check.sh
├── recover.sh
├── deploy.sh
├── install_cron.sh
├── export.sh
├── cleanup.sh
├── archive_container_logs.sh
├── backup_db.sh
├── restore_db.sh
├── Dockerfile
├── Dockerfile.baseline
├── Dockerfile.single
├── compose.yml
├── Makefile
├── .env.example
├── .gitignore
├── .dockerignore
├── build/
├── conf/
├── web/
├── tests/
├── data/logs/
├── out/
├── backups/
└── README.md
```

运行数据目录与实际 .env 文件由初始化脚本生成，
不纳入 Git 源代码管理。

## 6. 核心脚本说明

| 脚本 | 功能 |
| --- | --- |
| init.sh | 检查依赖、初始化目录与环境变量 |
| generate_logs.sh | 生成固定或指定日期的模拟访问日志 |
| analyze.sh | 统计日志并生成分析报告 |
| import_report.sh | 将 CSV 统计结果写入 PostgreSQL |
| daily_report.sh | 每日日志生成、分析、归档与入库 |
| check.sh | 磁盘、内存、容器、端口及 HTTP 巡检 |
| recover.sh | 自动检测并尝试恢复异常容器 |
| deploy.sh | 一键部署与镜像版本回滚 |
| install_cron.sh | 安装项目定时任务 |
| cleanup.sh | 七天历史文件清理 |
| archive_container_logs.sh | 容器运行日志按日期归档 |
| backup_db.sh | PostgreSQL 业务数据库全量备份 |
| restore_db.sh | 独立测试数据库恢复演练 |

## 7. 自动化运行机制

所有任务采用北京时间。

| 执行时间 | 任务 |
| --- | --- |
| 每5分钟 | 自动巡检、异常告警与故障恢复 |
| 每天00:05 | 生成并分析前一天的完整模拟日志 |
| 每天01:00 | PostgreSQL 全量备份 |
| 每天02:00 | 容器日志归档与七天历史文件清理 |

使用 crontab -l 查看定时任务。

系统正常运行时无需每天重新部署。

## 8. 数据管理

固定实验数据：

- data/logs/access.log
- 固定100000条模拟访问日志
- 默认日期为2026-11-26
- 默认随机种子为42

每日模拟数据：

- data/logs/daily/
- 按日期生成约8万至12万条模拟日志
- 已存在的日志直接复用
- 同一日期重复入库不会产生重复统计记录

历史报告保存在 out/history/ 中。
最新报告保存在 out/ 根目录中，
Web 看板直接读取最新统计文件。

正式项目中的基准报告保存在 out/baseline/。

PostgreSQL 保存每日统计指标，而非全部原始日志。
数据库使用 Docker 命名卷实现持久化。

每日日志、历史报告和容器日志归档保留7天。
固定实验日志、基准报告、性能实验数据和数据库备份
不参与七天自动清理。

## 9. 常用操作

### Makefile 命令

```bash
make help
make build
make up
make check
make report
make deploy
make cron
make backup
```

其中 make deploy 支持部署失败回滚；
make build 和 make up 为独立的构建、启动操作。

### 固定实验日志分析

```bash
./generate_logs.sh

./analyze.sh \
    --log data/logs/access.log \
    --top 10 \
    --out out/baseline
```

### 每日分析

```bash
./daily_report.sh
```

也可指定已经结束的历史日期：

```bash
./daily_report.sh --date 2026-11-25
```

### 巡检与故障恢复

```bash
./check.sh
./recover.sh
```

### 清理预演

```bash
./cleanup.sh --dry-run
```

确认待清理项目后，才执行实际清理：

```bash
./cleanup.sh --apply
```

### 数据库备份与恢复演练

```bash
./backup_db.sh
```

查看实际生成的备份目录：

```bash
ls -lh backups/db/
```

恢复演练命令：

```bash
./restore_db.sh --backup BACKUP_DIR
```

将 BACKUP_DIR 替换为实际备份目录。

恢复脚本使用独立测试数据库，
不会覆盖正式业务数据库。

## 10. 主要实验结果

### 固定日志分析实验

| 指标 | 结果 |
| --- | ---: |
| 总请求数 | 100000 |
| 独立 IP 数 | 3500 |
| 5xx 错误数 | 2987 |

### 镜像优化实验

| 构建方式 | M3 实测镜像大小 |
| --- | ---: |
| 常规 Debian 基础镜像 | 163.3 MB |
| Alpine 轻量级镜像 | 63.0 MB |
| 最小化多阶段镜像 | 26.2 MB |

最小化多阶段镜像相较常规镜像减少约83.94%。

以上为 Docker 24.0.9 下 2026-11-26 的三组实测结果，统一采用
`docker image inspect` 的 `.Size` 字节数（十进制 MB）。旧开发环境的
Disk Usage 字段不与这组结果混用；最终镜像查询值可能随源码版本变化。

### 自动化运维实验

| 实验 | 实测结果 |
| --- | --- |
| Docker 24 独立环境首次部署（2026-11-26 记录） | 14.462 秒 |
| Docker 24 干净克隆首次部署（2026-11-27 记录） | 14.442 秒 |
| 模拟部署失败回滚 | 已验证，镜像与原有业务文件保持一致 |
| 自动故障恢复 | 已验证，容器恢复 healthy |
| 数据库全量备份与恢复演练 | 已验证，全部业务记录逐字节一致 |

首次部署实验在预装 Docker 和提前准备基础镜像的
独立项目环境中完成，不包含操作系统及 Docker 安装时间。

## 11. 带数据迁移

`./export.sh` 导出适合提交的源码与镜像；`./export_migration.sh`
另外保存日志、报表、备份目录、数据库和非密码设置，供换电脑继续使用。
它不复制云服务器 SSH 私钥和原有数据库密码。目标机生成新密码，
创建独立 Compose 项目和数据库卷。详见 `migration/迁移说明.txt`。

```bash
./export_migration.sh --out /home/ecs-user/logops-migration-final
# 将整个输出目录复制到另一台已准备好 Ubuntu 22.04 / Docker 24 / Compose v2 的机器
cd /path/to/logops-migration-final
bash restore.sh --dest "$HOME/logops-migrated" --port 18080
```

导入不安装 Cron，不执行日报，不改变备份时的指标；完成文件、数据库和
HTTP 核对后，在迁移目录中手工执行 `./deploy.sh` 可再验证从构建到日报的全流程。
只在准备让此副本接管定时任务后安装 Cron，因为安装脚本会替换本账号旧 LogOps 任务。
离线镜像的 CPU 平台必须与目标机一致，目前打包的是 linux/amd64。




