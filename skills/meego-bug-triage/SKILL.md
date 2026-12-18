---
name: meego-bug-triage
description: Meego（飞书项目，默认 llmops 空间）缺陷单的判定 → 验证 → 回复 SOP。读单子和附件（截图 / GIF 录屏），判断问题属于 Engine/Runtime、BFF（agentpro）还是前端（llmops-web）；先问用户在哪个已配置的环境复现（也可以由用户提供新环境），再按单子描述的原路径复现并截图取证；交付结论、修复建议和证据，经用户授权后在 Meego 发带证据的评论。本机和无图形界面的 Linux 服务器都能用。Use when the user pastes a meego.larkoffice.com issue link or asks "是否是engine这边的问题 / 如何修复 / 验证一下 / 在meego里评论 / 回复缺陷单".
---

# Meego 缺陷单：判定 → 验证 → 回复

`$SKILL_DIR` 指本文件所在的目录。
- **脚本调用**：下文的 `triage-env`、`envq`、`cdp.mjs`、`img.sh` 都在 `$SKILL_DIR/scripts/` 下，都能直接执行。一律写**绝对路径**，例如 `<$SKILL_DIR 的绝对路径>/scripts/cdp.mjs pages`。不要依赖 PATH；shell 变量也不跨命令保留。
  - **不要把“命令 + 参数”存进一个变量再用 `$C` 执行**，比如 `C="node …/cdp.mjs"`、`K="kubectl --kubeconfig …"`。zsh 不拆分变量，会报 `no such file or directory`。kubeconfig 用 `export KUBECONFIG=…`。
- **进环境查数据**：`envq <env> sql|api|deployed|sh`，见第 4 节。不要再手写 ssh + kubectl + mysql 的包装脚本。
- **环境配置**：地址、ID、端口、仓库都在配置里，用 `triage-env` 读取：
  - `envs`：列出已配置的环境；
  - `list [<env>|common|local|repo]`：看某个前缀下的值；
  - `get <key>`：取单个值。
  本机覆盖过的值会标 `[local]`。团队默认值在 `$SKILL_DIR/references/env.defaults`，本机覆盖在 `~/.config/meego-bug-triage/env`；`triage-env` 用不了时直接读这两个文件。
- **用法说明和部署的坑**：见 `$SKILL_DIR/references/environments.md`（**按需读取**：仅在需要进环境查库、调接口、复现或核对部署时再读；纯代码判定无需预读）。文中的 `qa.web_url` 等都是配置 key。
- **输出语言**：所有面向用户的分析、结论、修复建议、交付摘要与评论草稿统一使用**简体中文**（即使读取的代码、日志或 CLI 输出为英文）；文件路径、代码符号、命令、接口名、JSON key 与日志原文保留原值，不要翻译。
- **meegle CLI**：细节以 `meegle` skill 为准。没装那个 skill 时，用 `meegle <cmd> --help` 或 `meegle inspect <cmd>` 查。
  命令卡住不返回时，可能在等交互输入（比如升级确认）。这时加上 `</dev/null` 重跑，并提醒用户升级 meegle。

## 0. 环境自检（换机器后第一次用时做）

逐项检查，缺的项告诉用户怎么装。缺的只是复现要用的依赖时，不影响判定和回复。

| 用途 | 检查 | 缺失时 |
|---|---|---|
| 读单、评论、上传附件（必需） | `meegle auth status --format json` | `npm i -g @lark-project/meegle`，然后 `meegle auth login --host meego.larkoffice.com`。服务器上加 `--device-code`，由用户在自己的浏览器里完成授权 |
| 读三层代码（判定必需） | `git ls-remote $(triage-env get repo.engine.url) HEAD` | 需要 code.byted.org 的 SSH key 和仓库权限，见第 3 节 |
| 看 GIF、缩图 | 运行 `img.sh`，报错会说明缺什么 | 有以下任一即可：ffmpeg、ImageMagick、`pip install pillow`、macOS 自带工具 |
| 驱动网页（CDP） | `node --version` ≥ 22，并且装了 Chrome 或 Chromium | 不需要做网页复现时可以不装 |
| 进集群 | `envq <env> deployed` 能列出镜像 | 按环境准备：配了 `<env>.kubeconfig` 的，本机要有 `kubectl`，并向团队要 kubeconfig 文件；配了 `<env>.ssh` 的，要能 ssh 登录控制机（密码按次提供） |
| 查部署日志（可选） | `bytedcli --version` | 只有核对 QA 流水线日志时才需要 |
| 本机配置 | `triage-env list local`、`triage-env list repo` | 和本机不符的项用 `triage-env set` 改，例如 `repo.*.path`、`<env>.kubeconfig`、`local.cdp_port.*`。这些改动只写本机文件，更新 skill 时不会被覆盖 |

## 1. 流程和授权

判定（第 3 节）→ **问用户在哪个环境复现**（第 4 节开头）→ 复现取证 → 交付 → 经用户授权后回复 Meego（第 5 节）

**默认交付**：在对话里给出结论、修复建议（写法见第 5 节「修复建议」）、证据（截图要给出本地路径，用户能直接打开），以及三项状态（见第 5 节）。

**任务从飞书等 IM 下发时**（比如 botmux 会话，判断方法：`botmux execution current --json` 能返回当前会话）：
- 用户可能在手机上，看不到本地路径。截图要用 `botmux send --images <png>` 发回当前话题，发之前先执行一次 `botmux skill show botmux-send` 看用法。
- 需要用户选择时，列出带编号的选项，让用户回复编号。

**以下对外动作必须由用户明确要求**：发或改 Meego 评论、上传附件、@ 人、改代码提 MR、部署。没有授权时，先给用户看草稿。
- 发评论的授权也覆盖之后**更新同一条评论**，用来补上 MR 链接、ADR 编号这类评论里已经承诺的内容（`--action update`）。
- 新的复测结果、改变了的结论，要发新评论，需要再次授权。
- 交付时问下一步，选项里要有「发评论并修复」。三个会话里用户都是两件一起要。

| 用户说法 | 效果 |
|---|---|
| 指定了环境，比如 "去 QA 验证一下" | 第 4 节直接用这个环境，不再问 |
| "只判定" / "不用复现" | 跳过第 4 节，不查无关环境的部署或流水线 |
| "确定就在 meego 评论" / "整理一下回复在 meego 上" / "发吧" | 可以发评论，评论里可以带截图和 @ |
| "修一下" / "提 MR" | 进入第 6 节的修复流程 |
| "发吧，然后修" / "开，发" | 两件都做：先发评论，再进第 6 节 |
| "单子上有新评论，看下" | 第 2 节「跟进新评论」 |
| "和 X 是不是同一个问题" | 第 3 节「是否同一个问题」 |

## 2. 读单

```bash
meegle url decode --url "$URL" --format json        # 取 work_item_id 和 simple_name，不要自己从 URL 里截
meegle project search --project-key <simple_name> --format json   # 得到 project_key（llmops 是 656da7c71566d86ebd66afb2）
W=~/.cache/meego-bug-triage/work/$ID; mkdir -p $W    # 固定路径：上下文压缩后还能找到；截图、日志、复现脚本（不含密码）都放这里
meegle workitem get --project-key $P --work-item-id $ID --fields _all --auto-paginate > $W/item.json   # 内容多，先落盘再提取需要的字段
meegle comment list --project-key $P --work-item-id $ID --auto-paginate > $W/comments.json             # 已有的结论、单子流转的历史
meegle attachment +download "<file/stream/download URL>" --project-key $P --work-item-id $ID --output $W/a1.png --overwrite
file $W/*        # 扩展名不可信，.png 常常其实是 GIF 录屏；没有 file 命令时用 head -c 6 看文件头
```

- **meegle 的返回**：先看有没有 `error` 字段。429 限流时等几秒重试。不要用 `2>/dev/null` 丢掉 stderr 再接 `json.load`，否则空输出只会报 JSON 解析错误。
- **GIF 录屏**：`img.sh frames $W/a1.png $W/frames <秒>`。帧文件名带时间点，最后一帧一定会保留。录屏短的话把间隔调小，挑开头、状态变化处、结尾这几帧来看。
- **看图**：用所在工具的看图能力，比如 Claude Code 的 Read、Codex 的 view_image。工具不能看图时，请用户描述关键画面，或者只依赖文字和数据证据。
- **证据来源**：用户在对话里贴的截图也算证据。后面引用时，要分清是原单附件还是本轮复现截的图。
- **要记下的信息**：
  - **触发路径**：对话发起 / 定时任务 / 立即执行 / 端侧
  - 账号、环境、版本
  - 出问题的时间点
  - 期望结果和实际结果
  - 页面上的原文
- **信息不足**：缺环境、时间、触发路径、复现步骤这些关键信息，又没法从附件推断时，不要猜。把“还缺哪些信息”列进交付内容。
- **单子带了会话 ID、任务 ID 或时间点**：当该环境已配 `ssh` 或 `kubeconfig` 且当前任务允许访问时，先用 `envq` 查原单当时的落库数据（常用查询见 environments.md），往往不用复现就能确认现象；若环境未配集群接入（如仅配 `web_url`）或用户要求“只判定”，跳过查库并在归因状态注明该环境未核实。

### 跟进新评论

用户说"单子上有新评论"时：
1. `comment list` 找出晚于我方最后一条回复的评论。`creator` 只有 user_key，用 `meegle user search` 查是谁。
2. 下载评论里的附件，录屏照常抽帧（长录屏把间隔调大，比如 5 秒）。
3. 回看我方旧评论承诺过什么（MR、修复版本），`git log --grep` 找到修复提交，再核对它是否已部署（第 4 节「复查已修复的单子」）。
4. 判断新评论属于哪种：旧问题没修好、修复后的新问题、对结论有异议、请求复测。然后按第 3、4 节处理。
5. 回复时开头写“回复 @作者：”，状态里如实写本轮做了什么，比如“采用报告人录屏，本轮未另行复现”。

## 3. 判定属于哪一层

先拿到三样证据：
- 用户看到的症状和操作路径；
- 能复现问题的请求或事件序列；
- 第一个出问题的是哪一层。

| 层 | 配置 key（url / branch / path） | 备注 |
|---|---|---|
| Engine / Runtime | `repo.engine.*` | 分支 `release` |
| BFF（doubaowork-server） | `repo.bff.*` | 分支 `trunk_dbwork` |
| 前端：Web | `repo.web.*` | 分支 `trunk_dbwork`，主要看 `packages/hiwork-ui` |
| 前端：桌面客户端 | `repo.web.*` | 曾从 `master` 构建；**2026-12-17 起远端已无 `master`**，Tron 流水线改为手动触发、构建所在分支，先读 `origin/trunk_dbwork`。版本对应 commit 的查法见 environments.md |

**获取代码**，按顺序找：
1. `triage-env get repo.<x>.path`；
2. 本地已有的 checkout，用 `git remote get-url origin` 和 `repo.<x>.url` 对比；
3. 都没有时，克隆到 `~/.cache/meego-bug-triage/repos/<x>`，不要克隆到用户当前的项目目录：
   `git clone --filter=blob:none --single-branch -b <branch> <url> <dir>`

第 2、3 步拿到目录后，执行 `triage-env set repo.<x>.path <dir>` 记下来。

**读代码**：
- 先 `git fetch`，再读 `origin/<branch>`。**不要读本地分支，可能已经过时。**
- 要拿到 `文件:行`，用 `git grep -n <pat> origin/<branch> -- <path>`，或者 `git show origin/<branch>:<path> | sed -n 'a,bp'`。
- 部分克隆的仓库里，`git log -p` 和 `git blame` 会按需下载历史，务必限定路径。

**判定方法**：
- **沿数据流找第一个出错的位置**：Engine 返回值 → BFF 映射或落库 → 前端 store 和渲染。Engine 返回的值是对的、BFF 原样透传、前端却显示错了，就不是 Engine 的问题。
- **先看是否已经修过**：`git log origin/<branch> --grep=<关键词>`，找到的提交时间要和环境镜像的构建时间对比。镜像 tag 只能用来核对版本；修复到底有没有生效，以复测结果为准。
- **代码符合设计，但和报告人的期望相反**：比如实现遵循 ADR，单子却按另一种理解报了 bug。这时不要自己按 ADR 划定修复范围，把「维持现有设计」和「按报告人的期望改」作为选项交给用户定，可以和选环境放在同一次提问里。
- **缺能力类单子**（agent 答不了、做不到，而不是某一层返回错了）：没有“第一个出错的位置”可找。先找到这类会话的 agent 实际拿到哪些工具（工具集按 agent 类型或产品组装的地方），再全仓搜同类能力是否已经存在、只是没开放给这类 agent。结论写成“X 能力只给了 Y”或“哪里都没有”，按能力缺口处理，口径交给 PM 定。
- **引用依据**：PRD 要给链接和章节。PM 在群里的口头答复要标明是口头答复，不能写成“PRD 原话”。

### 是否同一个问题

用户问"这个单子和 X 是不是同一个问题"时：
1. 两单逐项对比：触发路径、入口、现象、时间点、账号和环境。
2. 用 `envq` 查两边报告人当时的落库数据，比如 `task_run`、会话消息。
3. 还分不清时，按两单的差异各设计一个复现变体，用复现结果或报告人录屏的帧确认对方遇到的是哪一种。
4. 结论用表格列出：共同的根因、新单独有的部分、各自归哪一层。评论里写上关联的单号。

## 4. 验证（复现）

### 选环境

用户已经指定了环境，或者说了只判定，就跳过这一步。

1. 先在正文里简短给出初步结论：属于哪一层、关键依据、置信度。不要把长篇分析塞进提问里。
2. 同一轮里，用所在工具的提问方式（Claude Code 里是 AskUserQuestion）只问一句“在哪个环境复现验证？”。工具不支持提问，或者任务是从 IM 下发的，就在正文末尾列编号选项。选项如下：
   - 已配置的环境（来自 `triage-env envs`），最多 3 个，描述里写 `desc` 和 `web_url`。单子上写的那个环境排第一，标为推荐。
   - 「不复现，只判定」。
   - 需要新环境时，让用户从工具自带的“其他”输入框填，并在问题里写好填写模板：`web_url=… ; ssh=user@host 或 kubeconfig=路径 ; 密码（只在本轮使用，不保存）`。
3. 用户给了新环境时，取一个前缀，用 `triage-env set <env>.<key> <value>` 把不涉密的值存下来：`desc`、`web_url`、`ssh` 或 `kubeconfig`。默认只存本机；团队都要用时加 `--shared`。
4. 用 `triage-env list <env>` 读出该环境的所有值。若该环境只配了 `web_url` 而无 `<env>.ssh` / `<env>.kubeconfig`（半配置环境），`envq` 无法接入集群——需要查库或复现时向用户索要接入信息；拿不到时只做代码层归因，并在状态中标明该环境未核实。缺 `tenant_id`、`user_id` 这类 ID 时，有集群访问权限就**自己查**（`envq <env> sql iam`，查 `user` 表），查到后 `set` 进配置；实在查不到再问用户。

**密码**：ssh 控制机、网页登录所需密码只在本轮使用，不存进任何地方；ssh 优先复用已有连接，失败再向用户要（见下文「凭据」）。

**提前选环境**：光读代码定位不了问题时，不用等判定完，提前做这一步。

**端侧问题**：选的是对应的后端环境，再加上本地 HiWork 客户端（端口 `local.cdp_port.client`）。不能只开网页复现。

### 复现

**按单子写的原路径复现。** 单子写的是定时任务触发，就等定时任务到点触发，不能用对话代替。
测试任务的名称和提示词要像测试数据，比如 `[复现-$ID] …`。

**探测方式**：选最窄的那种，只有必要时才动 UI。各环境的具体值用 `triage-env list <env>` 查，请求头写法见 `references/environments.md`。

| 想证明 | 手段 |
|---|---|
| Engine 返回了什么 | `envq <env> api gateway\|server <METHOD> '/?Action=X' ['<json>']`。脚本自己开随机端口的 port-forward，自动带 X-Top 请求头；gateway 自动补 Version，server 要在路径里自己写 `&Version=` |
| BFF 返回了什么 | 页面里：`cdp.mjs api <Action> [GET\|POST] '<json>'`，用页面的登录态。没有页面时：`envq <env> api bff <METHOD> /api/v1/...` |
| 落库状态 | `envq <env> sql <db> <<< "select ..."`。每个库分开查，表和字段见 environments.md 的「常用查询」 |
| 部署的是哪个版本 | `envq <env> deployed [新代码独有的字符串]` |
| 页面实际行为 | 用 CDP 驱动浏览器（见下文），截图取证 |
| 其他集群操作 | `envq <env> sh <<'EOF' … EOF`，kubectl 可直接用，`$NS` 已设好 |

`envq` 对 HTTP ≥ 400 以非 0 退出。agent 的权限策略拦截某条命令时（如 iam-dev 上的 `kubectl exec`），不要绕过，用 `ENVQ_PRINT=1` 打印脚本交给用户执行。

**并行会话**：控制机、port-forward、ssh 连接、本地客户端都可能有别的会话在用。
- 只停自己启动的进程（记下 PID）。不要 `pkill` 别人的 port-forward；`envq` 用的是随机端口，不会冲突。
- 不要 `ssh -O exit` 共享的 ssh 连接，它 30 分钟不用会自己断开。
- 驱动本地客户端的界面之前，见 environments.md「本地 HiWork 桌面客户端」。

**凭据**：
- 密码不要写进文件、memory 或评论。
- **先试，不行再要密码**：`envq` 会先复用已有的 ssh 连接（`~/.ssh/cm-%C`，别的会话建的也能用）。只有它报“no reusable connection”时，才向用户要控制机密码，然后执行一次 `SSHPASS='<密码>' envq …`。之后 30 分钟内的调用都不用再给。
- 网页登录的密码用 `PW='<密码>' cdp.mjs type --env PW` 输入，不要写成 `type <密码>`。

**UI 复现（CDP）**：`CDP_PORT=<local.cdp_port.browser> CDP_TARGET=<URL 片段> <绝对路径>/cdp.mjs <命令>`，所有命令见 cdp.mjs 文件头。**动手前先读完 `$SKILL_DIR/references/cdp.md`**：点按钮、等状态、登录、目标页、启动浏览器（含服务器和 Docker、中文字体）、验证码、本地客户端、抓网络日志、定时截图都在里面。最容易踩的两条：
- **窗口在后台时**，页面的 `visibilityState` 是 hidden，前端会暂停轮询，看起来像“消息不刷新”的 bug。判断任何实时刷新问题之前，先执行 `visible`。`Page.bringToFront` 不管用。曾经因此误报过一张单（7404045935）。
- **本地客户端的 CDP 等于完全控制这个客户端**：只能走 SSH 隧道，不要把端口暴露在公网，用完立即断开。

### 取证

截图不是越多越好。每张图都要回答一个问题。

| 问题类型 | 至少要有 |
|---|---|
| 页面表现、桌面端操作、定时触发本身就是验收点 | ① **触发入口**：能看出是怎么触发的，比如“云端 · 定时”标签、任务名 ② **现象** ③ **对照**：刷新或切换会话后恢复，或者另一层的同一份数据是对的 ④ 修复后，在同一位置再截一张 |
| 纯后端问题 | 带时间点的 LogID、RunID、接口返回或落库行就够了，截图可有可无 |

- **截图文件**：命名为 `$W/<ID>-<序号>-<场景>.png`，例如 `7403693132-1-trigger.png`。截完自己看一遍，确认拍到了想要的状态。
- **脱敏**：贴出去之前检查截图和 `net.log`，里面不能有 token、cookie、带签名的 URL。
- **交付**：截图交付与 IM 发图规则见第 1 节。

### 复查已修复的单子

1. 先确认环境里跑的确实是新版本：`envq <env> deployed '<新代码独有的字符串>'`。它会列出镜像 tag 和构建时间、hibot-engine 的 helm 历史，以及各二进制里这个字符串出现的次数。QA 部署可能显示成功，实际装的却是旧包。
2. 交付里写清四个时间：修复合入、镜像构建、环境上线（helm 历史）、报告人测试。报告人测试时新版本可能还没上线。
3. **说“没部署”之前**，先确认部署流水线不是正在跑。不要凭 memory 里的旧版本号下结论，以当场查到的为准。
4. iam-dev 经常跑分支构建：`dev-<MR>-iam-dev` 镜像里除了这个 MR，还带着构建时已合入的其他提交。在 iam-dev 上通过，不代表 release 构建也包含这个修复。
5. 再按原路径复测，并按上面的取证要求截图。

### 清理

- **测试会话保留**，不要删：评论里会引用这些会话 ID，用户也要自己去看。
- 还会继续触发的东西要停：取消还在跑的 run，暂停（不是删除）循环的定时任务。还原改过的状态，比如置顶。
- 只有用户要求删除时，才按 `environments.md` 里的顺序删。
- 结束自己启动的 port-forward 和 Chrome 进程。共享的 ssh 连接不用关。
- 截图、日志、复现脚本留在 `$W`，用户可能还要看，复测时也能直接复用。

## 5. 回复（Meego 评论）

### 三项状态

交付内容和评论都要写清下面三项状态，结论不能超出证据：
- **复现**：`已复现（<环境>，<时间>）` / `已用数据核实（<环境>：原单的落库或接口数据），未走 UI` / `采用报告人录屏/截图，本轮未另行复现` / `未复现（已尝试：…；还缺：…）` / `未尝试`
- **归因**：`已确认（<证据>）` / `代码层已确认，<环境> 未核实（<缺什么>）` / `推断，未验证（<依据>）`。证据覆盖了报告人当时的环境和版本，才算“已确认”。
- **修复验收**：`未修复` / `已合入 <分支>，部署未核实（<MR>）` / `已部署 <环境>，待复测（<MR>，<镜像 tag>）` / `已在 <环境> 复测通过（<时间>）`。没用 `envq <env> deployed` 查过，就不写“已部署”或“待部署”。

### 评论结构

按顺序写，没有内容的段可以省略。尖括号里的内容按证据填写，**不要预设结论**：

```markdown
@负责人<!-- mention:{...} --> **排查结论：<问题在哪一层；属于 Engine 时写“Engine 问题，修复见 <MR>”>**

**状态**：复现 <…>；归因 <…>；修复验收 <…>

**原因**
- 按数据流写，每条都引用到 `仓库 仓内相对路径:行` 或函数名并标明分支（草稿里不要省略目录路径）

**<环境> 复现**（账号、时间含 UTC+8 时区、版本或镜像 tag、测试任务或会话 ID）
1. 步骤 → 现象
2. 对照组

<截图：每张图前用一句话说明看点，并注明来源：原单附件 / 本轮复现>

**修复建议（<负责方>）**
草稿与正文同标准，须按下面「修复建议」写清用户可见效果与影响范围，不要压缩成一句概要

**另外**：顺带发现的、归属不同的问题，单独说明
```

**期望行为已由 PM 或 PRD 明确决定的单子**（不是明确的 bug，且目标规则已定）：把“原因”和“复现”两段换成下面三段（若 PM 尚未定规则、仅给待选方向，仍用上面的标准结构，并在「修复建议」注明“方案确定后补充”）。
- **要实现的效果**：PM 的规则，写成编号的验收点。
- **现在的状况**：哪些已经满足（附证据），哪些还不满足（编号，写到文件和函数）。
- **如何做**：负责方、分支、编号步骤，以及预计什么时候生效。

### 修复建议

用户看不懂只写代码改动的方案。曾经因为用户没看懂，选错方案，MR 只能返工。
- **每个方案先写用户看到的效果**，比如“弹一张卡片列出 3 个任务，确认一次全部删除”，再写改哪里。
- **必须写影响范围**：
  - 哪些入口受影响：对话、表单、定时触发、端侧；
  - 单个和批量的情况分别怎样；
  - BFF 和前端要不要跟着改。
- 有多个方案时，标出推荐方案和取舍，加上验收条件。
- **方案还没选定时就发评论**，评论里只写方向，写明“方案确定后补充”。不要把还没确认的方案和复测预期写进去。

### 发送

> 🔴 STOP · CHECKPOINT：以下命令会向 Meego 写入真实数据（上传附件、发评论、@ 通知）。未获用户本轮明确授权前，只输出草稿，严禁执行。

```bash
# 1. 缩图并上传（先用 img.sh shrink <in> <out> 1400），记下返回 JSON 里的 file_url 和 file_token
meegle attachment +upload $W/<ID>-1-trigger.png --resource-type 14 --project-key $P --work-item-id $ID
# 2. 在 $W/comment.md 中这样引用图片（用 heredoc 写入）：![触发后](<file_url>)<!--<file_token>-->
# 3. 发送；需要 @ 并通知时，加 --notify-user-list <user_key> --notify-user-type user_key
meegle comment add --project-key $P --work-item-id $ID --content "$(cat $W/comment.md)"
# 4. 回读，确认渲染正常、每个 file_token 都在
meegle comment list --project-key $P --work-item-id $ID --auto-paginate
# 发错了用 --action update --comment-id <id> 修改，不要重复发
```

- **上传结果**：`file_url` 和 `file_token` 在返回 JSON 的顶层（2026-12-06 核对；旧版本可能包在 `.data` 里，两处都看）。
- **图片格式**：必须写成 `![描述](file_url)<!--file_token-->`。只写 URL 时，图片可能显示不出来。
  - 回读时，存下来的是 `![](file_url)`，描述和 token 注释都会被去掉，这是正常的。数 `![](` 的个数并核对 URL，不要按 token 找。
- **@ 人**：
  - 先查：`meegle user search --user-keys <邮箱或user_key> --project-key $P --format json`（**没有 `--emails` 参数**，邮箱也传 `--user-keys`），得到 `lark_user_id`、`user_key`、`name_en` 和 `email`。
  - 评论和草稿里写 `@名字<!-- mention:{"id":"lark_user_id_<lark_user_id>","cn_name":"名字","en_name":"<name_en>","email":"<email>","blockType":"AT_USER_BLOCK"} -->`，注释前面不能有空格（不要只写纯文本 `@名字`）。
  - 通知参数用 `user_key`。
- **Markdown 坑**：
  - `**标签：**内容` 不会加粗，因为收尾的 `**` 前面是标点、后面紧跟文字。要写成 `**标签**：内容`。
  - 加粗里不要放行内代码，比如 `` **…`session/updated`…** `` 会渲染错乱。
- **措辞**：只写事实和证据。推断标明“推断，未验证”。不评价别人的代码。

## 6. 收尾

> 🔴 STOP · CHECKPOINT：修改代码、新建分支、提 MR 或删除测试数据均须用户明确授权；多方案未选定时先问选哪个，不要默认按推荐方案动手。

- **属于 Engine，用户要求修复时**：
  1. 有多个方案、用户只说“修”没选时，先问选哪个。不要默认按推荐方案做。
  2. 从 `release` 新开分支。
  3. 按仓库 AGENTS.md 的 MR 流程（`hibot-merge-request`、`hibot-code-review`）提 MR。
  4. MR 建好后，更新之前发的评论，补上 MR 链接（发评论的授权已经覆盖这一步）。
  5. 合入并部署后，按第 4 节复查。经用户同意后，发一条新评论写修复版本和复测结果。

  用户没要求修复时，只交付修复建议，不改代码。
- **不属于 Engine**：在结论里写清负责方。获得评论授权后，评论里 @ 对方。单子怎么流转、指派给谁，由用户决定。
- **兑现承诺**：结束前检查评论里写过的“MR 提交后补充”“部署后复测”这类承诺，做了的补上，没做的列进待办。
- **记录**：所在工具有持久记忆时，记一条：单号、归属结论、复现用的测试数据、`$W` 的路径、后续待办。没有持久记忆时，在最后的回复里给出这份摘要。
- **环境有变化时**：
  - 地址、ID、端口变了，用 `triage-env set` 更新。团队共用的值加 `--shared`，并提醒用户重新打包分发。
  - 用法说明或坑变了，直接改 `references/environments.md`。
