# 发布与推送说明（给接手的 Agent）

这个仓库是 Agent Fleet Monitor 的公开版。原始工程在作者 Mac 本地 `~/projects/agent-fleet-monitor/`，仓库是它的发布副本，2026-12-25 首次发布（MIT）。两边不会自动同步，改完代码要按本文流程推送，仓库才算更新。

## 什么进仓库，什么不进

进仓库：`Sources/`、`Tests/`、`packaging/`（脚本与 Info.plist）、`Package.swift`、`README.md`、`LICENSE`、`.gitignore`、`AGENTS.md`、`design/ui-guidelines.md`、`docs/` 里除下条外的文档。

永不进仓库（已在 `.gitignore`，同步时也要排除）：

- `dist/`、`archives/`、`.build/`、一切 `*.zip` / `*.app` 打包物
- `design/reviews/`、`design/previews/` 等评审截图
- `docs/storage-cleanup-*.md`（个人清理记录，含 PID）
- `docs/archive/`（历史文档，含项目启动文档等内部材料）

注意：上面两类 docs 在 Mac 原始工程里存在且要保留，只是不进公开仓库。同步时别把它们带进来，也别为了对齐把 Mac 上的删掉。

## 推送前必做：隐私扫描

每次推送前对将要提交的文件全量扫一遍，零真命中才推：

```bash
grep -rnE "sk-[A-Za-z0-9]{20,}|ghp_[A-Za-z0-9]{20,}|AIza[A-Za-z0-9_-]{20,}|GOCSPX-[A-Za-z0-9_-]{10,}|ya29\.[A-Za-z0-9_-]{10,}|BEGIN (RSA |EC )?PRIVATE KEY" Sources Tests packaging docs README.md
grep -rnE "wangjiweid|kevinosaka|odin620|@gmail|/Users/|曜宁|曜曜|宁宁" Sources Tests packaging docs README.md
```

- 命中逐条看：fixture 里的 `TEST_TOKEN_*`、`fake-*` 是假值，可以留；真值一律停下，先处理再推，处理完还要考虑轮换已暴露的凭证。
- 凭证只允许运行时从本机 App 数据读取、只驻内存。任何把 token/secret 写进源码、配置、文档、日志的改动都不许进仓库。
- 新增适配器或文档时同样适用；新 docs 先想清楚是给用户看的还是内部记录，内部记录不进仓库。

## 同步流程（Mac 原始工程 → 仓库）

在 Mac 工程目录里操作（首次先绑远程）：

```bash
cd ~/projects/agent-fleet-monitor
git remote add origin https://github.com/wangjiweidd/agent-fleet-monitor.git  # 只需一次
```

之后每次发布：

1. 确认 Mac 工程能构建、离线检查和真实查询按 `AGENTS.md` 规则验过。
2. 把进仓库范围内的文件同步到一个干净的仓库副本（或直接在工程里 `git add` 指定路径），排除上一节列的永不进仓库项。不要无脑 `git add -A`——先 `git status` 看清每一项。
3. 跑隐私扫描，零真命中。
4. 提交信息写清改了什么、影响哪个 Agent 的额度读取；涉及接口变化注明验证方式。
5. `git push origin main`，推完打开仓库页确认文件列表和 README 渲染正常。

README 以仓库里的发布版为准（带许可证、接口与品牌归属声明）；Mac 工程里的 README 是开发版，两边内容不一致时不要用开发版覆盖发布版，改 README 先改仓库这份再同步回 Mac。

## 其他约定

- 许可证 MIT，不要改；claude/codex 图标是第三方品牌，README 里的归属声明保留。
- 截图放 `docs/images/` 并在 README 引用；截图前确认画面里没有真实账号邮箱和额度以外的个人信息。
- 仓库 topics 已设（macos/swiftui/codex/claude/gemini/ai-agents/quota-monitor/menu-bar），新增 Agent 支持时补对应 topic。
- 发布节奏不用追每个 build；攒到用户能感知的变化再推，推之前把 `docs/validation.md` 更新到对应状态。
