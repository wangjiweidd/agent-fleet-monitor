# Fleet 编排实施清单

目标是用现有 Codex 与 Antigravity 执行并行子任务，记录可共享的进度、结果和交接上下文。

- [x] P0 验证本机 Codex CLI 0.172.0 与 Antigravity CLI 1.5.21 的结构化执行事件和成功回执。
- [x] P1 建立独立调度模块，验证任务依赖、执行尝试、共享进度快照和结果持久化。
- [x] P1 真实联调两个并行子任务及一个汇总任务。观察到并行运行、原生会话事件和两份结果传给汇总任务。
- [x] P1 离线验证依赖循环会在派发前被拒绝，执行失败时两级下游不会启动。
- [x] P1 增加单任务超时、整次工作流取消、运行锁与异常退出核对。验证核对会拒绝活跃运行，并且不会重派任务。
- [ ] P1 接入原生轮次的取消及结果对账。实现可证明安全的断点续跑。
- [x] P1 验证 Codex 和 Antigravity 在各自的权限模式下主动读取共享进度文件。两个 Agent 各自准确读出只写在文件里的对方任务 ID。
- [x] P2 在菜单栏和任务历史中加入任务编排入口，提供目录选择、两路派发、进度、结果和停止。
- [ ] P2 完成菜单栏安装版及按钮级实机验收。
- [x] P2 验证 Codex App Server 和 Antigravity ACP 的本机 stdio 初始化握手。
- [ ] P2 验证两个协议的执行事件、审批与原生取消。
- [ ] P2 验证 Codex App 原服务的会话读取与控制，以及 Antigravity App 历史导入。
- [ ] P3 按需接入 cay、WorkBuddy、千问办公和 Hermes，评估对第二大脑与 Skill 正本的引用。

## 图形入口

新版从菜单栏右上角菜单的“任务编排…”打开，也可从“任务历史”窗口进入。选项目目录，分别给 Codex 和 Antigravity 填任务，保留或关闭 Codex 汇总，再点“启动工作流”。

独立预览：`open .build/AgentFleetWorkflowPreview.app`。预览只启动编排窗口。已构建和启动预览进程，界面自动化读取返回图像采集错误，未完成按钮级验收。现有安装版未更新。

## 当前开发入口

`swift run fleet-run <workflow.json> [进度目录]`

清单中的 `workspace` 是绝对路径。下面的示例用只读任务演示并行与汇总。

```json
{
  "workspace": "/absolute/path/to/project",
  "tasks": [
    {"id": "a", "executor": "codex", "prompt": "列出这个项目的入口文件"},
    {"id": "b", "executor": "antigravity", "prompt": "梳理这个项目的依赖"},
    {"id": "summary", "executor": "codex", "prompt": "汇总前置任务的结果", "dependencies": ["a", "b"]}
  ]
}
```

最多同时运行两个任务。每次调用创建新的运行 ID 和私有目录，打印 `progress.json` 路径。默认在 `~/Library/Application Support/AgentFleetMonitor/workflows` 下。JSON 原子更新，记录尝试和原生会话 ID、最后阶段与结果。每个 Agent 的提示中附带状态文件路径，依赖任务的输出直接传给下游。知识仍按需引用项目或第二大脑。

当前走本机 PATH 上的 CLI。Codex 使用只读沙箱和临时会话，Antigravity 使用 plan、sandbox 和打印模式。验收使用一次性目录和无工具提示。原生会话 ID 用于核对事件，临时 Codex 会话可能无法事后打开。任务指令和前置结果会作为 CLI 参数，并随执行发送给所选 Agent，适合经过选择的工作内容。首次联调保留范围为只读工作流、单次运行和两个执行器，快照采用 JSON。

## 停止与异常恢复

- 清单可设置 `"timeoutSeconds": 300`，默认 300 秒，适用于每个本机执行器。超时任务的下游会被阻止。
- 运行时按 Ctrl+C 会停止继续派发，并尝试终止本次直接启动的本机 CLI。它只能确认直接子进程结束，远端轮次和 CLI 另行启动的进程需独立核实。
- 若运行器被强制退出，使用 `swift run fleet-run --reconcile <progress.json>` 核对快照。活跃运行持有的锁会阻止核对。已完成结果保留，原本在运行的任务标为待核实，未派发任务标为阻塞。核对本身不会启动 Agent。重新运行清单会创建一个新的工作流。

## 本轮验证

- `swift build --product fleet-run` 与 `swift build --product fleet-monitor` 通过。
- 真实联调在独立临时工作区执行，三个任务都收到了成功回执，汇总输出包含两个前置任务标记。
- `swift test` 在现有测试目标导入 XCTest 时停止。当前开发目录指向 Command Line Tools。
- 开发入口独立运行。本轮未替换安装中的菜单栏 App。
- `python3 packaging/check_orchestration.py` 覆盖超时、Ctrl+C 取消、异常退出核对、活跃运行锁、重复核对及依赖阻塞。使用模拟执行器，不调用线上服务。
- 两个官方本机协议均返回 `initialize` 成功响应。Codex 测试使用独立临时 home，握手未连接桌面 App。
