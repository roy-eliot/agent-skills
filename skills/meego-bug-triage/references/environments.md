# 验证环境速查（不含任何密码）

本文件只写用法和踩过的坑。地址、ID、端口这些具体值都在配置里，用 CLI 查看：`$SKILL_DIR/scripts/triage-env list`，只看某个环境就加前缀，比如 `list qa`。
下文用反引号括起来的 `qa.web_url` 之类都是配置 key，单个值用 `triage-env get <key>` 读取。
值有变化时用 `triage-env set` 修改。用法和步骤有变化时，直接改本文件。

密码、cookie、AK/SK 等凭据由用户在当次任务中提供，用完即丢，不能写进文件、配置、memory 或评论。

## 通用约定

- 所有组件都在 namespace `common.namespace` 下。service 和端口见 `common.svc.*`；MySQL 在 pod `common.mysql_pod` 里，二进制路径见 `common.bin.*`。
- 只读调用 Engine 和 BFF 不需要登录，带上 `X-Top-Tenant-Id: <env>.tenant_id` 和 `X-Top-User-Id: <env>.user_id` 即可。调 BFF 还要加 `X-Trace-Product-Code: doubaowork`。
- BFF 的接口大多要带 `workspaceId=personal-doubaowork-<user_id>`。
- curl 一律加 `-m <秒>`：ClusterIP 不通时，请求会一直挂住，不会报错。
- 镜像 tag 的格式是 `v3.3.0-<unix 时间戳>`，时间戳是构建时间，不是 commit 时间。`dev-<MR>-iam-dev` 这种 tag 是 MR 的构建产物。

| 组件 | 配置 key | 说明 |
|---|---|---|
| Engine server | `common.svc.engine_server` | Session、ListMessages、ListProjects、DeleteSession |
| Engine gateway | `common.svc.engine_gateway` | Task Center 和 Chat，请求带 `?Action=<X>&Version=<common.api_version.task_center>` |
| Registry | `common.svc.registry` | GetEndpoint，用来看设备是否在线，Version 用 `common.api_version.registry` |
| BFF | `common.svc.bff` | REST 接口，例如 `/api/v1/schedule-tasks`、`/api/v1/chat/session?...`，body 用 camelCase |
| 网关访问日志 | pod `top-server-*` | `[AccessLog]` 行带完整的 ReqBody 和 StatusCode。可以按 LogID（就是 BFF 日志里的 request_id）查到前端实际发出的请求体。日志量大，只保留约 5 分钟，要尽快抓 |
| MySQL | `common.mysql_pod` | 库：`hibot`（Engine）、`agentpro`（BFF，时间为 UTC）、`iam`。跨库 join 会报 collation 错误 |

确认某个改动是否已经部署：`envq <env> deployed '<新代码独有的字符串>'`，同时用一个肯定存在的字符串跑一次做对照。

## 常用查询（`envq <env> sql <db>`）

表名和字段已经和 `hibot_engine` release 分支的建表 SQL 核对过（2026-12-05）。记不清字段时先 `show columns from <表>`，不要猜。

| 库.表 | 用途和关键字段 | 时间格式 |
|---|---|---|
| `hibot.task` | 定时任务：`name`、`schedule_status`、`deleted_at`、`input_config`（JSON，提示词等）、`schedule_spec`、`metadata` | 毫秒时间戳 |
| `hibot.task_run` | 每次触发：`task_id`、`status`、`origin`、`scheduled_at`、`error_code`、`exec_snapshot`（JSON，触发时的配置快照） | 毫秒时间戳 |
| `hibot.runtime_sessions` | 会话：`id`、`title`、`metadata`（对话框显示的模型等）、`active_run_id`、消息分表位置 | UTC datetime |
| `hibot.runtime_runs` | 每轮运行：`session_id`、`status`、`prompt`、`source`、`metadata` | UTC datetime |
| `hibot.runtime_inbound_messages` | 进入运行的消息：`session_id`、`status`、`envelope`（JSON，含 model_id） | UTC datetime |
| `hibot.runtime_messages_<后缀>` | 会话事件，64 张分表：`sequence`、`run_id`、`event_type`、`payload` | UTC datetime |
| `agentpro.chat_session` | BFF 会话：`id` 是 BFF 会话 ID，`runtime_session_id` 是 Engine 会话 ID。两者不同，页面路由里用的是后者 | UTC |
| `agentpro.chat_query` | 每次提交：`chat_session_id`、`execution_target`、`error_code` | UTC |
| `agentpro.chat_run_stat` | 运行统计，含 `model_id` | UTC |
| `iam.user` | 用户 ID | |

跨库 join 会报 collation 错误，每个库分开查。

```sql
-- 会话事件：先查分表后缀；message_shard_status 是 legacy 时，表名就是 runtime_messages
select message_shard_status, message_shard_table_suffix from runtime_sessions where id='<sid>';
select sequence, run_id, event_type, convert_tz(message_time,'+00:00','+08:00') t
  from runtime_messages_<后缀> where session_id='<sid>' order by sequence;
-- 任务和最近几次触发
select id, name, schedule_status, deleted_at, input_config from task where name like '%<关键词>%';
select id, status, origin, from_unixtime(scheduled_at/1000) at, error_code from task_run
  where task_id='<id>' order by scheduled_at desc limit 5;
-- 最近用过的模型 ID（agentpro 库；ChatStream、SubmitChatQuery 要用）
select model_id, count(*), max(created_at) from chat_run_stat group by model_id order by 3 desc limit 5;
```

## BFF Action 速查（`cdp.mjs api <Action> [GET|POST] '<json>'`）

在客户端页面里，`api` 会自动补 `workspaceId`；在网页里要自己传 `workspaceId=personal-doubaowork-<user_id>`。

| 场景 | Action 和要点 |
|---|---|
| 定时任务 | GET：`ListScheduleTasks`、`GetScheduleTask`、`ListScheduleTaskChatTasks {taskId}`。POST：`Create/Update/Delete/Pause/ResumeScheduleTask`、`RunScheduleTaskNow` |
| 读会话历史 | `GetChatSession {runtimeSessionId, projectionMode:"client_projected"}`，事件字段在 `e.data` 下，`e.event` 是类型 |
| 追问 | `SubmitChatQuery`，必填 `sessionId`（BFF 会话 ID）、`clientRequestId`、`text`、`executionTarget`、`modelId`、`approvalPolicy`，缺了返回 400。`clientRequestId` 必须是 UUID：http 页面里没有 `crypto.randomUUID`，在外面用 `uuidgen` 生成 |
| 回答确认卡片 | `RespondChatUserInput {sessionId, runId, requestId, status:"answered", answers:{confirm:{answers:["confirm"]}}}` |
| 项目 | `ListChatProjects`、`SaveChatProject`（不是 `ListProjects`） |
| 删会话 | `DeleteChatTask {sessionId}`，只在用户要求清理时用 |
| 新对话 | `POST /api/bypass/doubaowork/api/v1/chat/stream?Action=ChatStream&Version=<common.api_version.bff>`，body 带 `modelId`、`approvalPolicy`、`projectionMode:"client_projected"`、`text`，返回 SSE。用 `cdp.mjs eval` 里的 fetch 调 |

Action 名或字段拿不准时，查 BFF 仓库的 `idl/*.thrift`，不要靠试。

## QA（dbwork-qa）

- **用户端网页**：地址是 `qa.web_url`，租户 `qa.web_tenant`，账号 `qa.web_user`，密码问用户。用本机 Chrome（`local.cdp_port.browser`），本地客户端登录的是 iam-dev 的租户。
  - 登录分两步：先在 `请输入租户名称` 填租户，点 `下一步`；再填 `请输入账号`、密码和 `请输入验证码`。这些都是输入框的 placeholder，`cdp.mjs clicktext` 能直接匹配。
  - 填表前先 `eval location.href`，已经登录就跳过。
  - 图片验证码由用户输入。
  - 会话页的路由是 `/product/doubaowork/chat/<runtimeSessionId>`，定时任务页是 `/product/doubaowork/cron`。
  - `doubaowork-web` pod 里只有 nginx 和首页，前端代码要看仓库。
- **k8s 控制机**：`qa.ssh`，密码问用户，没有配置 key 登录。
  - 节点上访问不到 ClusterIP，要先在控制机上执行 `kubectl port-forward svc/<s> <本地端口>:<端口> &`，再 curl `127.0.0.1`。
  - 也可以用 `ssh -L` 把端口转发到本机。
- **MySQL**：`kubectl exec -i <common.mysql_pod> -- sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD"'`。密码从 pod 的环境变量里读，不要打印出来。
- **部署链路**：
  1. 流水线「hibot 构建打包-new」`qa.pipeline.build`，env 选 `qa.build_env`。
  2. 「hibot-dbwork-qa 部署」`qa.pipeline.deploy`。
  3. 模块部署 `qa.pipeline.module_deploy`。
- **坑 1**：模块部署时，如果 TOS 下载失败（`InvalidAccessKeyId`），会静默重装缓存里的旧包，流水线照样显示绿色。
  每次部署后，都要比较运行中的镜像 tag 和构建产物的 `v3.3.0-<ts>` 是否一致。
- **坑 2**（2026-12-03）：hibot 模块部署和 doubaowork 部署同时跑时，hibot 包下载成功了，安装阶段却装成了 `doubaowork` 模块（日志里出现 `install module doubaowork begin`）。结果 hibot 没有升级，流水线照样是绿的。
  - 确认 hibot 是否真的上线：看 `helm -n vke-system history hibot-engine` 的时间，以及运行中的镜像 tag。
  - 部署日志在 Devops_shell 任务的 outputs 里：执行 `bytedcli bits job-run <id> --pipeline-run-id <run> --json`，取其中 `bet-result-sg/..._log` 的 URL。
- **核对缺陷时间点**：报告人测试的时间可能早于新镜像上线。用任务表的 `deleted_at`/`updated_at` 和 helm history 的时间对比。
- **说“还没部署”之前**：先看部署流水线是不是正在跑。曾经刚下完“需要重新部署”的结论，一分钟后 helm 就升级了。
- **没有控制机密码时查部署进度**（2026-12-15）：
  - `bytedcli -j bits pipeline-run list --pipeline-id <qa.pipeline.module_deploy>` 列出最近的模块部署。模块部署是串行的，前一个没跑完时后一个显示 `blocking`。每次部署前还要过「人工确认」。
  - 每次部署装了哪些模块：看 Devops_shell 任务 `inputs.run_context` 里的 `echo "..." > module_list`。
  - 构建用的分支和镜像 tag：看构建流水线 `hibot-agent 镜像构建` 任务 outputs 里的 `branch_name` 和 `specific_tag`。
  - run_context 里有明文的密码和密钥，只用 grep 取需要的行，不要整段打印或落盘。

## iam-dev（开发环境）

- **入口**：`iam-dev.web_url`，也可以用 `iam-dev.web_url_alt`。
  - 网关接口：`POST /api/doubaowork?Action=<X>&Version=<common.api_version.bff>`。
  - 对话接口：`POST /api/bypass/doubaowork/api/v1/chat/stream?Action=ChatStream&Version=<common.api_version.bff>`，返回 SSE。
- **k8s**：kubeconfig 要向团队申请。本机路径记在 `iam-dev.kubeconfig`，每台机器自己 `set`。
  - helm release 经常被流水线整体覆盖，手改的 ConfigMap 会在下一次部署时被还原。
  - 经常跑分支构建，比如 `v3.3.0-dev-<MR>-iam-dev-<ts>`、`v3.3.0-aigctag-<ts>`。在这里复测通过，不代表 release 构建也包含修复。
  - agent 的权限策略会拦截 `kubectl exec`（所以 `envq iam-dev sql` 和 `deployed` 带字符串时可能被拦）。这时用 `ENVQ_PRINT=1` 打印脚本交给用户执行。`port-forward` 不受影响，`envq iam-dev api` 可以直接用。
- **端侧问题在 iam-dev 复测时**，默认用本地客户端（`local.cdp_port.client`），它登录的就是 iam-dev 租户。
- **注意**：
  - `kubectl port-forward` 每条命令只能转发一个 service。
  - 重新部署后，旧的 port-forward 会断开，但本地端口仍被占用。要先 kill 掉旧进程，再重新转发。
  - 想知道部署的是哪个 commit，change-cause 注解可能是旧的，以实际行为为准。

## 本地 HiWork 桌面客户端

- 客户端在 llmops-web 仓库（`repo.web.*`）的 `apps/hiwork-app` 里。
- **测试用的安装包从 `master` 构建**，不是 `trunk_dbwork`。流水线是 `.codebase/pipelines/tron-ci.yaml`，每晚约 23:00 跑一次（2026-12-03 核对）。
  - **2026-12-17 变化**：远端已没有 `master` 分支（`git ls-remote origin refs/heads/master` 为空）；`trunk_dbwork` 上的 `tron-ci.yaml` 改为 `trigger: manual`，构建触发时所在的分支（`TRON_BUILD_BRANCH: ${{ Head.Branch }}`）。看端侧代码先读 `origin/trunk_dbwork`，具体版本对应哪个分支/commit 以流水线运行记录为准。
  - 用户的客户端版本：top-server 访问日志里 `RegisterEndpoint` 请求的 `AppVersion`，或者 `hibot.registry_endpoints` 表的 `device_metadata`。
  - 版本对应的 commit：`bytedcli codebase pipeline runs list -R epscp/llmops-web --file tron-ci.yaml` 找到那次构建，再用 `bytedcli codebase pipeline artifacts download --branch master --artifact doubaowork-manifest-<platform>` 下载 manifest。不加 `--branch master` 会失败。
  - 修复是否在这个版本里：`git merge-base --is-ancestor <修复 commit> <构建 commit>`。
  - 不要解包本机安装的 app，会被权限策略拦截；`agentpro.desktop_release` 表里的数据也是旧的。
- **已安装的「豆包工作(私有版)-dev」和源码启动的 dev 客户端共用同一个 profile 和单实例锁**（2026-12-17）：装好的 app 在跑时，`pnpm hiwork:desktop` 打出 `DevTools listening` 后会静默退出。用户同意后，可直接重启已安装的 app 并开 CDP：`osascript -e 'quit app "豆包工作(私有版)-dev"'`，再 `open -a "豆包工作(私有版)-dev" --args --remote-debugging-port=9222`（服务地址用 `window.hiworkDesktop.getServiceDomain()` 确认；12-17 是 iam-dev，登录租户 hiwork）。
- **客户端是共享的**：几个 Claude 会话可能同时在驱动同一个 9222 客户端，曾经互相打断过。
  - 动界面之前，先用 `ListAgents` 看有没有别的 hibot-engine 会话正在用，再看当前路由（`eval location.href`）。
  - 能用 `cdp.mjs api` 完成的就不要动界面，只在截图时才切页面。
  - 切换会话用 `history.pushState` 加 `popstate` 事件，用完切回原来的路由。
- **窗口在后台时**，`visibilityState` 是 hidden，聊天队列会暂停轮询（`useChatQueue.ts`），新回复要刷新才出现。这不是 bug。判断实时刷新问题之前先执行 `cdp.mjs visible`。
- 启动：先导出 `.device-executor/dev/start.sh` 里的环境变量，再在仓库根目录执行 `pnpm hiwork:desktop --remote-debugging-port=<local.cdp_port.client>`。
- 通过 CDP 在页面里执行 `fetch("/api/doubaowork?...")` 时用相对 URL，会自动带上已登录的会话，不需要 cookie。请求头从 `window.__VeUser` 取。
- 用 API 创建的会话不能在本地设备上执行，需要本地执行的用例只能从客户端里发起。

## 删除测试数据（只在用户要求时）

默认保留测试会话。下面的顺序只在用户要求删除时使用。

1. 取消 run：`/api/v1/chat/run/cancel`。
2. 删除定时任务：`schedule-task/delete`。
3. 删除 chat task：`chat/task/delete`。

如果先删了会话，task_run 会一直停在 processing，直到 runTimeout（30 分钟）后才结束，这期间任务也删不掉。
测试中改过的置顶等状态，结束前要还原。
