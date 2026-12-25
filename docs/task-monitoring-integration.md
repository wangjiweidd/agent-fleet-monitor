# 任务监控

更新日期：2026-12-04。当前覆盖 Codex、cay、cld、WorkBuddy 的本机任务，以及 Gemini、Antigravity 桌面 App 当前账号的 Agent 会话；Claude 额度仍停用，历史桌面 hook 部分仅保留参考；ChatGPT 尚未接入。

## 展示与保留

- 首页额度优先，任务默认收起为摘要。展开后每页最多 12 条、四列三排；默认“待跟进”包含进行中、等待输入／确认、失败和状态待核实，“最近两周”显示全部已入列记录。更多菜单仍可打开任务历史。
- 每条显示来源、任务名称与状态；有数据时补充最近活动与终端编号。Codex/cay 使用原会话 name/title。cld 优先使用自定义会话名；否则明确以“任务：”标记本地工作摘要的目标或首次实质请求摘录，不将其冒充用户命名的会话。
- 当前列表只列最近 14 天有活动的任务；两周内不因完成、中断或失败设置额外自动移出期限。60 秒和 1 小时退出规则均已废止。
- 行末小叉仅隐藏监控条目，不停止或删除原会话；隐藏跨重启保存。同一会话有更新的明确执行事件时可重新入列。
- 已入列但状态暂不可确认的任务保留；新发现且没有执行状态证据的旧会话仅进入历史；Antigravity的近期空闲根会话可进入“最近两周”，不算活跃。过滤 automation，历史每个来源最多 150 项。
- 每 5 秒后台读本机记录；Gemini、Antigravity 各自独立每 30 秒查询，网络等待不阻塞其他来源。不切换窗口、不加载或恢复源任务；多来源不可读合并为一条短提示，旧活动状态降为待核实。

## 数据来源与边界

| 来源 | 读取方式 | 状态边界 |
| --- | --- | --- |
| Codex | 只读 `~/.codex/state_5.sqlite` 与 `thread_history_1.sqlite`，优先原会话 name，再回退 title | 最新轮次及工具事件；进行中超过 120 秒无新活动降为待核实，不能可靠区分所有等待审批或静默执行 |
| cay | 只读 `~/.codex-cay/state_5.sqlite` 与 `thread_history_1.sqlite` | 轮次状态及最后工具类型；任务 ID 使用 cay 前缀，与默认 Codex 不混淆；120 秒无活动降为待核实 |
| cld | 只读 `~/.claude/sessions/<PID>.json`，增量读取对应原生 transcript 的展示元数据，可读取既有有限任务摘要的目标 | PID、可执行文件和启动时间共同校验；busy 为进行中，idle/ready 为等待输入，进程消失后已观察的进行中任务标为中断。不覆盖普通聊天、Cowork 或云任务 |
| WorkBuddy | 按当前 account.uid 只读 `~/.workbuddy/workbuddy.db` 的 sessions，不读 transcript | custom_title 优先；过滤其他账号、自动任务、归档与删除；进行中超过 120 秒无活动降为待核实 |
| Gemini | 使用已连接的桌面当前账号，只读 `ListConversations` 和每个近期会话的最新 `ListConversationTurns` | 仅 `isAgentChat`，排除隐藏会话；优先会话状态，缺失时读取轮次完成／失败／中断／待确认标记。没有状态证据仅进历史；进行中超过120秒无新活动降为待核实 |
| Antigravity | 运行中桌面 App 的本机 `GetAllCascadeTrajectories`，只读摘要 | 仅普通交互根会话，按账号scope隔离；RUNNING／BUSY为进行中，IDLE按明确终止原因区分失败／中断，其余为空闲。空闲只进近期，不伪造成已完成；不保证完整历史 |

“已完成”表示当前轮次结束，不代表整个项目完成。内部数据库和链接格式可能随客户端升级变化。

cld 无需重启现有窗口或安装 hooks；每个进程按独立 session ID 显示。每份 transcript 每轮最多读 8 MiB，单行缓存最多 128 KiB；仅保留 100 字标题和 160 字活动摘录，跳过工具返回与思考正文，常见密钥格式隐藏。读取不连接 RPC socket、读取 peer key 或客户端登录文件。监控读取不会再次调用摘要模型。

Gemini 任务在 2026-11-22 经用户明确要求接入，复用已授权的桌面登录和内存令牌方式。会话历史最多150项，每轮最多核对12条近期任务的新轮次；未变化的已结束轮次复用状态，未知和活跃轮次持续核对。接口返回的对话只在内存中提取状态与时间，不保存正文、工具参数或思考内容；仅缓存最多100字的原会话标题、任务状态和原始活动时间，隐藏常见凭据格式。每个账号使用独立的任务ID前缀，切换或退出后清除旧账号当前任务，无法核实账号时不展示旧标题。429遵守Retry-After，网络、403及格式失败保留同账号已确认记录和原始时间。

## Claude Code 历史连接与断开（当前停用）

在设置中连接。观察器位于 `~/Library/Application Support/AgentFleetMonitor/claude-task-hook.py`，事件保存在同目录 `task-events/claude`。安装保留原 `.claude/settings.json` 字段和 hooks，并写入权限 0600 的 `settings.agent-fleet-backup-<UUID>.json` 备份；重复连接不会重复追加。

事件仅记录会话 ID、cwd、状态、时间、进程 ID 与可选标题，不保存 prompt、工具参数、对话正文或凭据，不输出审批决定。校验 Claude 来源进程，排除 OpenCode 等兼容调用者。同步观察内部限时 0.8 秒，hook 超时 1 秒，观察失败静默退出，不阻断任务。

断开只移除本工具的 hook 命令，保留其他配置及历史记录。已有会话可能需要新开 Code 任务才生效。Claude 额度来源仍是 Claude App，会话观察与 CLI 登录无关。

## 点击跳转

首页任务和任务历史均可点击。Codex 使用 `codex://threads/<UUID>`；Claude 使用已关联的桌面 session ID 生成 `claude://code/continue?session=<local_UUID>`；WorkBuddy 使用 `workbuddy://chat/<会话 ID>`；Gemini 使用安装版原生路由 `googlegemini://conversation/<会话 ID>`。

链接先校验 ID，不携带目录、正文或凭据。系统接受 URL 不等于每个客户端版本都能正确定位。

cld 点击时重新核对原生注册表的 session ID、PID、可执行文件及启动时间。cay 和默认 Codex CLI 按对应目录的精确会话锁文件查找正在运行的 Codex 进程，仅使用其当前 TTY，不依赖旧缓存编号。匹配已有 iTerm 窗口／标签页／分屏 session 或系统终端标签页，选中后切到前台；已结束、关闭或无法唯一定位时提示原因，不创建终端、不发送命令、不恢复或导入 CLI 会话。首次点击 CLI 任务可能需要 macOS 自动化授权；拒绝后提示在隐私设置中允许终端控制。

Antigravity 当前点击仅打开或激活对应 App，悬停说明“具体会话需在 App 内选择”；其具体会话深链尚未验证。自动监控仍保持后台，窗口切换只由点击触发。

## 验证边界

- 离线检查覆盖状态解析、两周筛选、automation、名称关联、手动清除与持久化、hook 安装／断开及隐私；命令见 [验证说明](validation.md)。
- 历史安装版已收到真实 Claude hook 事件并匹配桌面标题；等待审批完整流程及异常退出仍未完成全流程实测。
- Claude 既有 Code 会话跳转曾实测定位成功；WorkBuddy 实际点击跳转、安装版整行按钮和清除按钮的界面自动化验收尚未完成。
- ChatGPT 内置工具的读取能力不能直接移植到独立 App；当前没有经验证的后台任务来源，不用本地标题缓存伪造运行状态。

2026-11-08 本次离线检查覆盖两路同目录 cld、增量／不完整 JSONL、大记录丢弃、PID 复用、进程消失、密钥摘录隐藏及 cay 独立目录／ID。真实探针识别到两个原生 Claude 进程（其中一个等待输入、一个进行中）和进行中的 cay；安装版验收结果见 [验证说明](validation.md)。未终止用户正在运行的任务进行异常验证。

早期调查与验证见 [历史记录](archive/task-monitoring-history-through-2026-10-07.md)。
