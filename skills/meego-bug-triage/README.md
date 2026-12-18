# meego-bug-triage

这个 skill 处理 Meego 缺陷单，流程是：判定属于哪一层 → 按单子的路径复现 → 带证据回复。它不绑定某台机器，macOS 和 Linux 服务器（包括无图形界面的）都能用；Windows 没有测过。目录里不含任何密码。

> **仅限团队内部使用**：`references/env.defaults` 和 `environments.md` 里有内部环境的 IP、租户 ID、流水线 ID，不要外发或公开。

## 安装

先打包，在本机执行：

```bash
# COPYFILE_DISABLE 和 --exclude 用来去掉 macOS 的 ._* 和 .DS_Store，避免把它们带到 Linux 上
COPYFILE_DISABLE=1 tar --exclude='.DS_Store' -czf meego-bug-triage.tgz -C ~/.agents/skills meego-bug-triage
```

再在目标机器上解压，并让所用的 agent 工具能找到它：

```bash
mkdir -p ~/.agents/skills && tar xzf meego-bug-triage.tgz -C ~/.agents/skills
mkdir -p ~/.claude/skills && ln -sfn ~/.agents/skills/meego-bug-triage ~/.claude/skills/meego-bug-triage   # Claude Code
# 其他工具：链接或复制到该工具的 skills 目录
```

发到服务器上：

```bash
scp meego-bug-triage.tgz <host>:
```

然后在服务器上执行上面的解压命令。

## 首次使用

依赖由 agent 按 `SKILL.md` 第 0 节逐项检查。只有 `meegle` 必须先装好并登录：

```bash
npm i -g @lark-project/meegle
meegle auth login --host meego.larkoffice.com                 # 有浏览器时
meegle auth login --host meego.larkoffice.com --device-code   # 服务器上用，在自己电脑的浏览器里完成授权
```

## 配置环境：`triage-env`

环境地址、ID、端口、仓库路径都用这个 CLI 管理。为了能直接输入 `triage-env`，先把它链接到 PATH 里：

```bash
mkdir -p ~/.local/bin && for c in triage-env envq; do ln -sfn ~/.agents/skills/meego-bug-triage/scripts/$c ~/.local/bin/$c; done
```

常用命令：

```bash
triage-env envs                    # 列出已配置的环境（skill 复现前会拿这个列表问你选哪个）
triage-env list                    # 列出全部配置，[local] 标记本机覆盖过的项
triage-env list qa                 # 只看 QA；还可以看 iam-dev / common / local / repo
triage-env get qa.tenant_id        # 取单个值，可以在脚本里这样用：$(triage-env get ...)
triage-env set repo.bff.path ~/code/agentpro       # 改本机的值，写到 ~/.config/meego-bug-triage/env
triage-env unset repo.bff.path                     # 删除本机覆盖，恢复为团队默认值
triage-env set --shared qa.web_url http://x:1      # 改团队默认值（references/env.defaults），改完要重新打包分发
triage-env edit                                    # 用 $EDITOR 批量编辑本机配置
```

配置有两层，本机的优先：
- 团队默认值：`references/env.defaults`，随 skill 一起分发；
- 本机覆盖：`~/.config/meego-bug-triage/env`，更新 skill 时不会被覆盖。

key 名包含 password、token、secret、cookie、ak、sk 等字样时会被拒绝写入，凭据只在每次任务时临时提供。
改完脚本后可以跑自测：`bash scripts/triage-env.test.sh`、`bash scripts/envq.test.sh`。

## 进环境查数据：`envq`

按 `triage-env` 里的配置进环境：配了 `<env>.ssh` 的走控制机，配了 `<env>.kubeconfig` 的走本机 kubectl。

```bash
envq qa sql hibot <<< "select id, name from task limit 3"     # 查库，密码从 mysql pod 的环境变量里取
envq iam-dev api gateway POST '/?Action=ListTasks' '{}'        # 自己开 port-forward，自动带 X-Top 请求头
envq qa deployed 'some-new-string'                             # 镜像 tag 和构建时间、helm 历史、二进制里有没有这段代码
echo 'kubectl -n "$NS" get pods' | envq qa sh                  # 其他集群操作
```

ssh 会复用已有的连接。没有可复用的连接时，用 `SSHPASS='<密码>' envq ...` 给一次密码，之后 30 分钟内不用再给。

## 其他依赖

如果要读代码或在环境里复现，还需要：
- code.byted.org 的 SSH key，以及对应仓库的权限；
- 环境的访问权限（kubeconfig，或 QA 控制机的密码，密码在每次使用时提供）。

## 部署到服务器，用手机远程下发任务

适合电脑不在身边的时候：skill 在内网服务器上跑，你在手机飞书里给机器人发消息。桥接用 [botmux](https://deepcoldy.github.io/botmux/)，就是你 Mac 上已经在用的那个。

1. **准备服务器**：一台 Linux 机器，要能访问内网环境、code.byted.org、Meego 和模型服务。
2. **装 Claude Code 并登录。** 在工作目录里交互式运行一次 `claude`，信任这个目录。
3. **装这个 skill 和依赖。** 安装步骤见上文；要求见 SKILL.md 第 0 节，下面几项要特别留意：
   - meegle 登录时加 `--device-code`；
   - 配好 git SSH key 和 kubeconfig；
   - 执行 `triage-env set repo.*.path ...`，把仓库路径改成服务器上的；
   - 装 Chrome 或 Chromium，并且**一定要装中文字体**（`apt install fonts-noto-cjk`），否则截图里的中文全是方块。
4. **装 botmux 并新建一个机器人：**
   ```bash
   curl -fsSL https://raw.githubusercontent.com/deepcoldy/botmux/master/install.sh | sh   # 或 npm i -g botmux
   botmux setup    # 用飞书扫码；默认工作目录选服务器上的 hibot_engine
   botmux start    # 服务器重启后要重新执行
   ```
   **要给服务器单独建一个机器人，不要复用 Mac 上的那个。** 同一个飞书应用如果在两台机器上同时连着，每条消息只会随机投递给其中一台。
5. **在手机上下发任务**：私聊服务器上的机器人，或者在群里 @ 它，例如：
   `https://meego.larkoffice.com/llmops/issue/detail/<单号> 看下是否是 engine 的问题，去 QA 验证`
   - 消息里直接写明环境，就省掉一轮选择。
   - 截图会发回这个话题。
   - 网页登录需要验证码时，机器人会把验证码图片发给你，你回复验证码即可。
   - 确认结论后，回复“发吧”，它才会去 Meego 发评论。

**限制**：
- 桌面客户端不能在服务器上跑。端侧问题需要你的电脑开着客户端，并建好反向隧道，详见 SKILL.md 里的“本地 HiWork 客户端”。
- 电脑不在身边时，端侧问题只能先查后端部分。

**备选方案**：用 Claude Code 自带的 Remote Control（`claude remote-control`，在 Claude 手机 App 里操作）。条件比较多：
- 要用 claude.ai 账号登录；
- 服务器上不能设置 `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC`；
- Team/Enterprise 账号需要管理员开启这个功能；
- 进程要跑在 tmux 里；
- 会话内容会经过 Anthropic 的服务器，先确认是否符合公司的数据规定。

## 目录

| 路径 | 内容 |
|---|---|
| `SKILL.md` | 流程，给 agent 看 |
| `references/env.defaults` | 团队默认的地址、ID、端口、仓库，用 `triage-env` 管理 |
| `references/environments.md` | 环境的用法和踩过的坑，具体的值以配置 key 的形式引用 |
| `references/cdp.md` | UI 复现（CDP）细则：点按钮、登录、启动浏览器（含服务器和 Docker）、验证码、本地客户端、抓网络日志 |
| `scripts/triage-env` | 配置 CLI，自测脚本是 `triage-env.test.sh` |
| `scripts/envq` | 进环境查库、调 Engine/BFF 接口、看部署版本，自测脚本是 `envq.test.sh` |
| `scripts/img.sh` | GIF 抽帧、缩图。会自动选用机器上已有的工具：ffmpeg、ImageMagick、Pillow，或 macOS 自带工具。只缩小不放大，帧文件名带时间点，最后一帧一定保留 |
| `scripts/cdp.mjs` | 用 CDP 驱动网页：列出页面、跳转、执行 JS、截图、按文字点击、等待、输入（密码可以从环境变量读）、在页面里调 BFF，以及记录请求、状态码和页面报错。用 `CDP_TARGET` 指定要操作的页面；出错时以非 0 退出。需要 Node ≥ 22，不依赖任何 npm 包 |
| `scripts/gif_frames.swift` | img.sh 在 macOS 上的兜底实现 |
