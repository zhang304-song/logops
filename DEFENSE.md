# LogOps 现场答辩命令清单

在教室电脑用阿里云 Workbench 登录老师分配的组账号。除浏览器和备用的 Windows PowerShell 外，以下命令均在 **同一 Workbench 终端** 中逐段执行。先看结果，再运行下一段。

## 只需部署时

在空的工作目录中，若 Docker 和 Compose 已就绪且允许使用 8080，执行以下三条命令。正式答辩请直接从下方的上场前检查开始，按六步演示，无需部署两次。

~~~bash
git clone https://github.com/zhang304-song/logops.git
cd logops
time ./deploy.sh
~~~

## 上场前检查

记下老师给的浏览器访问地址和 Web 端口。确认教室网络获准访问该端口。勿改防火墙、安全组、Docker 服务或其他组资源。看板和报表无需登录，直连仅用于已限制来源的演示环境。

~~~bash
whoami
cd ~/work && pwd
ls -la
docker version --format 'Client={{.Client.Version}} Server={{.Server.Version}}'
docker compose version
~~~

课程环境为 Docker 24.x、Compose v2。第 4 步会复用本地镜像，缺少时自动拉取。若已知无法联网，可预先通过 Workbench 上传已校验的镜像包到本组 `~/work/`，执行 `docker load -i "$HOME/work/logops-images.tar.gz"`。无需恢复旧数据。

## 1　克隆并展示仓库（约 1 分钟）

在老师准备的空工作目录开始。若已有同名项目，先确认归属和当前部署目录，不要在旧目录内再次克隆。任一命令报错时先停下核对。

~~~bash
cd ~/work && git clone https://github.com/zhang304-song/logops.git && cd logops
pwd
git status -sb
git --no-pager log --reverse --oneline
if command -v tree >/dev/null; then tree -a -L 2 -I .git; else find . -maxdepth 2 -not -path './.git*' | sort; fi
sed -n '/^### 三条命令部署/,/^### 浏览器访问/p' README.md
~~~

预期目录为本组的 `~/work/logops`，分支为 `main`。展示 README 中的部署、定时任务、巡检三条命令。现场先按以下顺序操作，故障演示前不安装定时任务。

## 2　初始化两次并设置端口（约 1 分钟）

~~~bash
./init.sh
envsum=$(sha256sum .env)
./init.sh
printf '%s\n' "$envsum" | sha256sum -c -
grep -E '^WEB_(BIND|PORT|INTERNAL_PORT)=' .env
~~~

第二次应显示“.env 已存在，跳过”和 `.env: OK`。不要展示整份 `.env`。密码由脚本随机生成。

**默认直连用 8080**。新克隆且端口为 8080 时，可跳过下面前两行。若老师分配其他端口，只替换第一行的数字。现有项目也可在确认目录后用此段切换到直连。宿主机端口由 `WEB_PORT` 控制，容器内部端口保持原值。

~~~bash
PORT=8080
sed -i -e 's/^WEB_BIND=.*/WEB_BIND=0.0.0.0/' -e "s/^WEB_PORT=.*/WEB_PORT=$PORT/" .env
grep -E '^WEB_(BIND|PORT|INTERNAL_PORT)=' .env
PORT=$(sed -n 's/^WEB_PORT=//p' .env)
docker compose config -q
docker compose ps -a
ss -lnt "sport = :$PORT"
~~~

首次部署时若出现已有容器或端口已被占用，先看下方排错说明。请勿停止不确定归属的服务。配置检查使用 `-q`，避免输出密码。

## 3　生成固定日志并核对三项指标（约 1 分钟）

~~~bash
./generate_logs.sh
./analyze.sh --log data/logs/access.log --top 10 --out out/baseline
head -n 25 out/baseline/report.md
head -n 14 out/baseline/summary.csv
wc -l < data/logs/access.log
awk '{print $1}' data/logs/access.log | LC_ALL=C sort -u | wc -l
awk '$9 ~ /^5[0-9][0-9]$/ {n++} END {print n+0}' data/logs/access.log
~~~

固定样例依次为 **100000** 次请求、**3500** 个独立 IP、**2987** 条 5xx。这里核对的是 `out/baseline/`。部署后看板使用前一天的日报，样本量随日期变化。

## 4　部署并在教室浏览器打开看板（约 2 分钟）

~~~bash
time ./deploy.sh
~~~

脚本分别检查 `nginx:1.31.8` 和 `postgres:16-alpine`，只拉取缺失项。每个镜像默认超时 120 秒，首次下载也计入耗时。看到 `PASS: LogOps 一键部署成功` 后再执行以下检查。

~~~bash
docker compose ps
docker compose exec -T web whoami
docker image inspect "$(docker compose images -q web)" --format '{{.Size}} bytes'
./check.sh
PORT=$(sed -n 's/^WEB_PORT=//p' .env)
curl -fsS "http://127.0.0.1:$PORT/health"
curl -fsS "http://127.0.0.1:$PORT/report/summary.csv" | head -n 4
head -n 4 out/summary.csv
cat out/latest_date.txt
~~~

两个容器都应为 `healthy`，Web 用户为 `nginx`，健康接口返回 `OK`，CSV 前四行相同。若部署失败，先看首次报错，不要把旧容器的健康状态当作本次成功。

**切到教室电脑浏览器**。输入 `http://服务器IP:8080/`，将“服务器IP”和端口换为老师给的可达地址及上一步的 `PORT`。若提供了专用入口则用该网址。对照页面日期与 `out/latest_date.txt`，核对总请求数，点击下载 CSV 和 Markdown。终端请求首页会显示 HTML 源码，只有浏览器才会绘制看板。

讲解时说明分工。Shell 负责日志和调度，Web 只读发布报表，数据库独立持久化。磁盘 80% 和内存 90% 为预警阈值，磁盘需为日志增长和备份预留空间，内存短暂波动可通过复检判断。

## 5　停止本组 Web，触发告警并恢复（约 1 分钟）

先确认当前目录和容器属于本组。只停 Web，保持 DB 运行。连续执行，避免自动巡检先恢复服务。

~~~bash
pwd
docker compose ps
docker stop "$(docker compose ps -q web)"
./check.sh
echo "巡检退出码=$?"
tail -n 6 out/alert.log
./recover.sh
docker compose ps
./check.sh
~~~

预期首次巡检返回 **1**，记录故障。恢复后双服务回到 `healthy`，再次巡检通过，刷新浏览器能看到看板。

## 6　查看挂载并验证重启后数据一致（约 2 分钟）

~~~bash
docker inspect --format '{{.Name}}{{range .Mounts}}{{println .Type .Source "->" .Destination .RW}}{{end}}' "$(docker compose ps -q web)" "$(docker compose ps -q db)"
~~~

Web 的日志、配置和报告是只读绑定挂载，最后一列为 `false`。DB 数据目录使用可写命名卷。以下命令在同一终端定义只读查询函数，并将对照结果保存在本组临时目录。

~~~bash
verify_dir=$(mktemp -d)
db_snapshot() {
  docker compose exec -T db sh -ec 'exec psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -p "$PGPORT"' < migration/business-snapshot.sql
}
sha256sum data/logs/access.log out/summary.csv out/report.md out/errors_5xx.log > "$verify_dir/files"
db_snapshot > "$verify_dir/before.csv" && wc -l "$verify_dir/before.csv"
docker compose restart web db && docker compose up -d --no-build --pull never --wait --wait-timeout 120
docker compose ps
sha256sum -c "$verify_dir/files"
db_snapshot > "$verify_dir/after.csv" && test -s "$verify_dir/before.csv" && cmp "$verify_dir/before.csv" "$verify_dir/after.csv" && echo '数据库业务记录一致'
./check.sh
~~~

四项文件校验都为 `OK`，业务记录一致，重新打开看板。演示后由老师归档清理，勿删除卷、清理整台服务器或重置 Docker。

## 教师抽查时的补充命令

**参数和依赖**　以下缺参和缺依赖测试分别预期返回 2 和 1。模拟缺少 Docker 时只对一个子进程设置 PATH。

~~~bash
./analyze.sh --help
./analyze.sh
echo "缺参退出码=$?"
no_docker=$(mktemp -d)
for cmd in bash dirname date; do ln -s "$(command -v "$cmd")" "$no_docker/$cmd"; done
PATH="$no_docker" ./init.sh
echo "缺依赖退出码=$?"
~~~

**备份、恢复与清理预演**　有时间时另行运行。恢复使用独立测试库，清理仅列出候选对象。

~~~bash
./backup_db.sh
ls -lt backups/db/
./cleanup.sh --dry-run
cat conf/crontab.template
make help
~~~

备份成功后将下行的目录名换为本次输出的实际名称。

~~~bash
./restore_db.sh --backup backups/db/本次备份目录名
~~~

仅在老师允许写入本组定时任务时执行 `./install_cron.sh`，随后用 `crontab -l | grep LOGOPS_CRON_` 核对。

## 现场排错

- **GitHub 暂时不通**　直连仓库失败且老师允许离线克隆时，把同版本的 `logops-source.bundle` 放进 `~/work`。在没有同名目录时运行 `cd ~/work && git clone ./logops-source.bundle logops && cd logops`，从第 1 步的 `pwd` 继续。
- **镜像拉取失败或超时**　保留当前项目与 `.env`。网络恢复后重试 `time ./deploy.sh`，或将已校验的 `logops-images.tar.gz` 上传至本组 `~/work/`，在项目目录执行 `docker load -i "$HOME/work/logops-images.tar.gz" && time ./deploy.sh`。成功后继续第 4 步的检查。
- **Compose 显示一串变量未设置**　用 `pwd`、`git rev-parse --show-toplevel` 和 `ls -la .env*` 核对目录，首次克隆先执行 `./init.sh`。旧实例不要重新生成数据库密码。
- **刚克隆就有健康容器**　用 `docker compose ls` 核对配置文件路径。再执行 `docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$(docker compose ps -q web)"`。路径不符先联系老师，不要在新目录接管原实例。
- **已有部署仅更换端口或绑定地址**　先在原项目目录修改 `.env`，再执行 `docker compose config -q && docker compose up -d --no-build --pull never --no-deps --wait web`，用 `docker compose ps` 确认映射。单独 restart 不会重建端口映射。
- **服务器自检正常但教室浏览器打不开**　核对是否使用 `http://`、实际地址和端口。直连应显示 `0.0.0.0:宿主机端口->8080/tcp`。请老师确认教室网络访问入口，勿自行放宽网络规则。
- **首页显示但图表为空**　访问同一站点的 `/report/summary.csv` 和 `/report/latest_date.txt`，再用 `docker compose logs --tail 20 web` 核对报表加载情况。

<a id="ssh"></a>
## 备用方式　SSH 本地端口转发

仅在老师允许从教室电脑直接 SSH 登录并转发端口时使用。Workbench 登录本身不代表具备该权限。直连模式已正常时跳过本节。

在 **Workbench 的原部署目录** 中，若希望只允许服务器本机访问，执行以下命令。服务尚未部署时，改完配置后执行第 4 步的 `./deploy.sh` 即可。

~~~bash
sed -i 's/^WEB_BIND=.*/WEB_BIND=127.0.0.1/' .env
docker compose config -q && docker compose up -d --no-build --pull never --no-deps --wait web
docker compose ps
grep '^WEB_PORT=' .env
~~~

在 **教室电脑 PowerShell** 中输入实际账号、地址与服务器 Web 端口。转发期间保持窗口打开。

~~~powershell
$login = Read-Host "本组用户名@服务器地址"
$webPort = Read-Host "服务器 WEB_PORT，例如 8080"
ssh -o ExitOnForwardFailure=yes -N -L "127.0.0.1:18080:127.0.0.1:$webPort" $login
~~~

浏览器打开 `http://127.0.0.1:18080/`。按 Ctrl+C 关闭转发。要恢复直连，在原目录重新设置第 2 步的绑定和端口，按排错说明重建 Web。
