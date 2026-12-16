# Git、CI 与合并

执行任何仓库修改、回复、CI 操作或合并决策时读取本文。命令以 bytedcli 0.136.0 为准；命令界面可能变化，因此实时写操作前必须验证当前 `--help`。

## 仓库预检

只能在通过 [owner-policy-and-worktree.md](owner-policy-and-worktree.md) 创建或验证、且已授权的专用 worktree 中工作。source/primary checkout 仅用于发现，可以是脏的。

1. 验证 worktree 的 Git common directory 和 Codebase remote 与不可变 MR 范围匹配。
2. 使用 `bytedcli --json codebase mr get <MR_URL>` 读取 MR，并记录 source branch/head 和 target branch/head。
3. 确认本地分支是已记录的私有 `codebase-mr-autopilot/...` 分支，其 base 是预期 MR source head，且不存在无关用户变更。私有本地分支不需要与远端 MR source 分支同名。
4. 按需确认 push 权限和分支保护。
5. 如果 checkout 因未知/崩溃 run 而为脏，停止。不得 stash、discard 或覆盖无法解释的工作。
6. 绝不能在 `source_repo_path` 中运行修改命令；使用 `git -C <repo_path>`，或把直接步骤 Worker 的工作目录明确设为专用 worktree。

## 选择纳入 target 的方式

纳入 target 有两种方式，默认选 merge，因为它不改写已推送历史，因此不需要 force push，MR 上已有的审批也不会被清空：

| 条件 | 方式 |
|---|---|
| 默认（含 MR 已有任何审批时） | `git merge refs/codebase-mr-autopilot/<mr-key>/target`，普通快进推送 |
| 仓库 `MergeMethod` 为 `rebase_merge`，且平台报告 MR 不可合并（`mergeable=false`），merge 无法消除该状态 | rebase，并按下文 lease 规则 force push；只在尚无审批时执行，已有审批则先报告并把决定交给人 |

仓库的 `MergeMethod` 来自 `mr get`，不要假定。下文凡写 `rebase` 的步骤，在默认方式下读作对应的 merge 操作；两种方式的 fetch、验证、冲突判据完全相同。

## 初始 rebase 与提交门禁 rebase

评论或代码修复批次开始时：

```text
git fetch <remote> \
  +refs/heads/<target-branch>:refs/codebase-mr-autopilot/<mr-key>/target \
  +refs/heads/<source-branch>:refs/codebase-mr-autopilot/<mr-key>/source
git rebase refs/codebase-mr-autopilot/<mr-key>/target
```

当 source 和 target remote 不同时，使用 MR 权威 remote。私有 ref 可避免非标准 remote fetch 配置留下过期 remote-tracking ref。rebase 前确认 fetch 得到的 SHA 等于最新 MR 元数据。

批次修复完成后，只 stage 明确属于该批次的路径，包括所有新测试文件，并检查 staged diff。如果仍有无关/无法解释的 untracked 文件，应阻塞，而不是假设 autostash 会保护它们。

`fix_batch` 在冻结 cutoff 后、构建 R2 证据前，先执行一次强制 fetch+rebase 把批次绑定到最新 target（见 [comments-and-review.md](comments-and-review.md)）。此后每次 commit 前立即再次 fetch，并始终运行：

```text
git fetch <target-remote> \
  +refs/heads/<target-branch>:refs/codebase-mr-autopilot/<mr-key>/target
git rebase --autostash refs/codebase-mr-autopilot/<mr-key>/target
```

只有预期批次路径均已 stage 且完成核对后，才能使用 `--autostash`。把 fetch 得到的 target head 与最近一次有效评审绑定的 head 比较。rebase 后，在测试或 commit 前验证预期 staged 变更已恢复。

- target 未变化：所需提交前 rebase 应为 no-op。只有 [execution-core.md](execution-core.md) 的 no-op 复用条件全部成立时，才复用已绑定验证；否则重新运行受影响验证。
- target 已前进：按下面的三级判据决定是否作废评审绑定。不得一律作废。
- 发生冲突：先读两侧内容再决定，不得一看到冲突就放弃。满足全部条件时自行解决：两侧可观察行为等价（算法、返回值、错误与副作用一致，差异只在命名、注释措辞或格式），解决结果保留两侧的文档与注释信息，且本批次验证能完整覆盖该文件。典型可解的是 add/add：两边各自新增了同一个等价实现。
  两侧行为不等价、取舍会改变本 MR 实际贡献什么、或验证覆盖不到时，才 abort、保存证据并返回 `blocked_rebase_conflict`；报告里写明两侧各自是什么、分歧点在哪，以及需要人做的决定。

### target 前进的三级判据

`target_bound`（最近一次有效评审绑定的 target SHA）与 fetch 得到的 `target_fetched` 不同时，`commit_reply` 必须先计算，不得直接作废评审：

```text
churn_delta = diff(target_bound, target_fetched) 的路径与符号集合
overlap     = churn_delta ∩ 本批次影响闭包（修改路径 + 直接契约路径 + 测试路径）
```

| 情况 | 处理 |
|---|---|
| `overlap` 为空，且 rebase 无冲突，且 rebase 后 prospective patch digest 未变 | **不消耗任何评审轮次或重绑定配额**。重跑受影响验证，把 `target_bound` 推进到 `target_fetched`，继续提交 |
| `overlap` 非空，或 rebase 有冲突 | 消耗一次重绑定配额，返回最早未使用的 `review_r2` 或 `review_r3` 给主控重新绑定评审 |
| 无法证明 `churn_delta`（target 被 force push、无共同祖先、影响闭包不完整或 digest 缺失） | 保守按“`overlap` 非空”处理 |

空交集路径必须把 `churn_delta` 路径清单、影响闭包路径清单、交集为空的证明、`target_bound` 的新旧值和重跑的验证命令写入 validation manifest。缺少其中任何一项就不得走空交集路径。

重绑定配额与评审预算相互独立，见 [comments-and-review.md](comments-and-review.md) 的有界收敛。配额耗尽时保留已知批次 diff、不提交，按 [contracts-and-state.md](contracts-and-state.md) 写出批次交接产物并返回 `blocked_target_churn`。

已知 source 分支落后于 target 分支时，绝不能 commit。

## 验证与提交

执行：

- 对每个已确认问题执行复现/定向测试。
- 受影响模块测试。
- 仓库要求的 lint、build、静态检查或生成文件检查。
- 每次 rebase 后重新验证输入绑定。target/HEAD/worktree/命令属性任一变化时重新执行受影响验证；只有可证明的 no-op 才按 [execution-core.md](execution-core.md) 记录并复用结果。

验证结果必须写入 manifest，至少包含命令、结果、target/HEAD/prospective patch/worktree digest、受影响包或模块集合、是否依赖网络/时间/外部服务、以及 `executed|reused`。复用时还要记录原结果路径/hash 和复用理由。缺少这些证据时不得复用。

commit 前检查精确 staged 文件列表和 staged diff。不得使用可能纳入无关文件的宽泛 add。

整个评论/评审批次优先使用一个内聚 commit。对于只有误报、重复或已修复问题的批次，不要创建空 commit。

push 前，确认远端 MR source head 仍等于预期的推送前 head。使用明确 refspec，把私有本地 `HEAD` push 到精确记录的 MR source 分支；绝不能依赖 upstream 默认值。

- 历史为 fast-forward 时，使用普通 `git push <remote> HEAD:<source-branch>`。
- rebase 改写了已授权 source 分支时，把 lease 绑定到此前观测到的精确 remote SHA：

  ```text
  git push --force-with-lease=<source-branch>:<expected-old-sha> \
    <remote> HEAD:<source-branch>
  ```

- 不得使用缺少精确 ref 和预期 SHA 的简写 `--force-with-lease`。
- 绝不能使用 `--force`。
- 发送修复回复前，重新读取 MR，确认已 push commit 就是 remote source head。

## bytedcli MR 与评论

机器可读操作优先使用精确 MR URL selector 和 JSON：

```text
bytedcli --json codebase mr get <MR_URL>
bytedcli --json codebase mr status <MR_URL> --page-size 100
bytedcli --json codebase mr reviewer list <MR_URL>
bytedcli --json codebase mr comment list <MR_URL> --status open
bytedcli codebase mr comment reply <MR_URL> --thread-id <id> --body-file <file>
```

不得调用 `mr review --approve`；合并门禁只观察人工审批。不得调用 comment resolve/unresolve。

## CI 诊断

先查看远端失败；不要先运行无关的本地全量测试。

```text
bytedcli --json codebase mr status <MR_URL> --page-size 100
bytedcli --json codebase checks list --mr <MR_URL> --page-size 100
bytedcli --json codebase checks get -R <repo> --id <check-run-id>
bytedcli codebase checks log -R <repo> --check-run-id <check-run-id>
```

大型日志写入当前 run 产物，并用 `rg` 搜索；不要粘贴到主控上下文。

对失败分类：

- `code_or_test_defect`：使用相同 rebase、验证和有界评审规则启动全新修复循环。
- `flaky`：只有具体不稳定证据时才 rerun。
- `infrastructure`：只有日志表明代码不应负责时才 rerun。
- `unknown`：收集更多证据或阻塞；不得猜测/反复 rerun。

## Check 操作与流水线重试

Check-run operation 是动态的。检查 JSON 中当前 `Operations` 数组，并选择 label/description 确实表示 rerun 的当前 operation：

```text
bytedcli --json codebase checks list -R <repo> --mr <MR_URL> --page-size 100
bytedcli codebase checks operate -R <repo> \
  --payload-json '{"CheckRunId":"<id>","OperationId":"<current-operation-id>"}'
```

绝不能硬编码通用 rerun operation ID。

对于 git-backed pipeline，运行前先发现其名称：

```text
bytedcli --json codebase pipeline list -R <repo> --branch <source-branch>
bytedcli --json codebase pipeline status -R <repo> --branch <source-branch> --pipeline <name>
bytedcli codebase pipeline run -R <repo> --branch <source-branch> --pipeline <name>
```

重试前记录 `HEAD + check/pipeline + failure fingerprint`。默认同一 fingerprint 最多重试一次。重复失败时返回 `blocked_ci_nonconvergent`，不再触发下一次运行。

## 合并门禁

入队前立即读取最新状态。必须同时满足：

- MR 为 open。
- 已满足人工审批要求。
- 不存在符合处理条件的评论或等待澄清 blocker。Agent 用证据回复后线程可以仍为 open，因为关闭权属于 Reviewer。
- required check 全部成功；没有 required pending/running check。
- MR 可合并。
- remote source head 等于已评审、已测试、已 push 的 head。
- source 不落后于 target；执行最终 target-head 比较/rebase 门禁。
- 授权包含 `merge_rebase`。

然后精确执行：

```text
bytedcli codebase mr queue enqueue <MR_URL> --merge-method <MR 的 MergeMethod>
```

入队前查询 queue entry。如果当前 MR/head 已存在 active entry，返回 `queued`，不再次入队。新入队后使用以下命令确认 queue 状态：

```text
bytedcli --json codebase mr queue entries <MR_URL>
bytedcli --json codebase mr status <MR_URL> --page-size 100
```

进入 queue 是 `queued`，不是 `merged`。直接 `merge_gate` 步骤持久化结果并返回主 Agent，随后释放 Cycle Run lease。`once` 在报告“已入队但未合并”后结束本次执行；`loop` 继续原生唤醒，并且只有后续 probe/`intake_sync` 确认 MR 报告 `merged` 时才停止。

如果 MR 关闭但未合并，持久化 `closed_unmerged`。如果 queue/check 状态变化或收到新的 Reviewer 反馈，主控在再次尝试入队前，把下一次 Cycle Run 路由到对应直接评论/CI 步骤。
