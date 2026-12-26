# Agent Fleet Monitor

同时在用好几个 AI Agent，最烦的是额度散在各家 App 里，挨个点开看还剩多少、什么时候重置。

Agent Fleet Monitor 是个 macOS 菜单栏小工具，把七个 Agent 的额度收进一个浮层：Codex、Gemini、Antigravity、Grok Bot、Muse、WorkBuddy、千问办公。5 小时和周额度、重置时间一眼看完，低额度橙色、用尽红色。顺带看本机各 Agent 任务跑到哪了、哪些在等你确认。

只读本机各客户端已有的登录状态，不收集、不上传任何数据，token 只驻留内存。

![Agent Fleet Monitor 额度浮层](docs/screenshot.png)

## 安装

下载 Release 里的 ZIP，解压把 AgentFleetMonitor.app 拖进「应用程序」。首次启动右键点「打开」（临时签名，没做公证）。需要 macOS 14+。

从源码构建（需要 Swift 工具链，无需完整版 Xcode）：

```bash
git clone https://github.com/wangjiweidd/agent-fleet-monitor.git
cd agent-fleet-monitor
bash packaging/preview.sh
open -n .build/preview/AgentFleetMonitor.app
```

启动后点击菜单栏 Fleet 图标查看额度与任务。`swift run fleet-monitor` 仅运行裸可执行文件，不适合作为菜单栏显示验证。退出、设置、自动刷新和任务历史位于浮层右上角“更多”菜单。

构建正式 `.app` 和 ZIP：`bash packaging/package.sh`。脚本使用临时签名，首次启动可在 Finder 中右键打开；更新后可能需要重新授权钥匙串。常用安装位置为 `/Applications/AgentFleetMonitor.app`。

## 额度与连接

| Agent | 当前默认来源 | 使用条件 |
| --- | --- | --- |
| Codex | 本机 `~/.codex/auth.json`，只读用量接口 | 保持账号有效 |
| Gemini | 本机 Gemini 桌面 App 当前账号，5 小时与周额度 | 首次在设置中连接并授权钥匙串；临时查询令牌仅保存在内存 |
| Antigravity | 运行中的本机 Antigravity App 当前账号，模型组周／5小时额度及各模型剩余额度 | 保持 App 运行并登录；后台只读查询 |
| Grok Bot | 本机客户端账号及系统钥匙串 | 在设置中连接授权 |
| Muse | 客户端直读未接入；可选 Chrome 网页备用连接，默认关闭 | 主动启用后，在 Chrome 默认用户登录 Muse；页面可关闭 |
| WorkBuddy | Chrome 默认用户官网会话 | 网页账号需确认；页面及客户端可关闭，可能需 Chrome Safe Storage 授权 |
| 千问办公 | 本机登录文件及 Safe Storage 钥匙串 | 保持账号有效，首次连接可能需授权 |

正常额度刷新默认每 5 分钟，Codex 间隔可设置；网络失败与限流会延长重试间隔。读取失败保留最后成功数据和原始时间，不将旧数字标为刚更新。内部接口、客户端存储或会话变化可能导致适配失效。

WorkBuddy 卡片内常驻**每日积分领取按钮**，直接显示可领取、领取中、已领取或暂不可领。千问办公显示当前账号的积分余额；当前客户端没有可用的只读签到状态接口，领取按钮显示“暂不可领”。自动刷新及打开浮层只查询资格，不提交领取。服务器返回为准，超时后只查询结果，不自动补发。见 [每日积分说明](docs/daily-credits-integration.md)。

## 任务监控

首页七个App分为两排鲜亮的独立毛玻璃卡片，使用清楚的图标、108／84pt细圆环与鲜亮的玻璃层次：上排Codex、Gemini用双周期圆弧展示额度；Antigravity双倍宽卡片将服务声明的Gemini、Claude／GPT两组并排，组标题与简称同行显示为“Gemini  Carbon • Neon • Hydrogen”和“Claude  Opus 5.5 • Sonnet 5.5”，各自5小时／周仪表及reset在下方。所有双周期统一左5小时连续、右周7段，不重复逐模型比例和reset。模型名单与旧缓存模型表隐藏编排入口及用户指定的Gemini 4 Argon、Gemini 3.8 Flash、GPT-OSS 120B；没有成员说明时保留组圆环，没有组汇总时保留基础模型额度。下排Muse、Grok Bot显示大号周百分比与重置时间，WorkBuddy、千问办公的“剩余积分”紧跟数字、与“本周”基线对齐，领取按钮常驻。实线和虚线圆环统一采用原生毛玻璃材质。额度、reset和成功更新时间默认可见。浮层最大宽1320pt，按屏幕可用宽度缩小；额度优先，任务默认收起。

任务默认收起为摘要，点击展开后默认查看“待跟进”：进行中、等待输入／确认、失败和状态待核实；“最近两周”保留全部已入列记录。展开后每页最多12条、四列三排；标题16pt半粗体并预留两行，来源／状态12pt、活动13pt，每项92pt。包含来源、原会话名、状态与有限活动摘录。仅列最近 14 天有活动的任务，过滤 automation；完成、中断记录保留在近期视图，可点击小叉隐藏。隐藏跨重启保存，更新的执行事件可重新入列；不停止或删除源会话。

每 5 秒后台读本机记录，Gemini 与 Antigravity 桌面 Agent 会话各自每 30 秒只读查询，网络等待不阻塞本机来源。Gemini 使用原会话标题与明确的会话／轮次状态，不从 App 运行或标题猜测任务进度。2026-11-08 经用户授权接入 iTerm 中的 cld 与 cay：cld 使用原生 PID／会话注册表，现有窗口无需重启；cay 使用独立的 `~/.codex-cay` 数据目录。卡片显示来源、任务、状态、有限的最近活动以及可读取的终端编号。Claude 额度仍停用，ChatGPT 任务尚未接入。状态和跳转存在来源限制，详见 [任务监控](docs/task-monitoring-integration.md)。

## 菜单栏与窗口行为

点击任务可打开对应 App 会话；cld、cay 和正在运行的 Codex CLI 可定位原有 iTerm／系统终端窗口与标签页。首次 CLI 跳转可能需要系统自动化授权；原会话已关闭时提示无法定位。Gemini 使用原生会话深链，Antigravity 当前打开 App 后需自行选择会话。

菜单栏百分比保留 `%`，积分只显示数字，单位保留在悬停说明中。异常来源优先显示短状态；正常时低额度用橙色、用尽用红色，周额度触及阈值时标明“周”。

临时额度弹窗由 `NSStatusItem` 与 `NSPopover` 管理。点击弹窗外、切换到其他应用或再次点击菜单栏图标均设计为收起；弹窗内及更多菜单可正常操作，原始点击继续传给目标窗口。独立固定悬浮窗不随外部点击关闭。

点击设置先关闭额度弹窗，设置期间隐藏独立悬浮窗；仅在此前启用“保持悬浮窗”时，关闭设置后恢复。手动关闭悬浮窗会关闭该选项。

原生窗口检查已覆盖事件队列和设置隔离；安装版屏幕外部点击复测尚未完成，见 [验证边界](docs/validation.md#尚未完成的验证)。

## 安全与本机数据

- 自动读取不切换源应用窗口、不要求设置页常开；窗口跳转仅由点击任务触发。不登录或改写客户端凭据。Gemini 经用户明确授权，以桌面 App 的现有凭据换取只在内存中使用的查询令牌；其他来源不自动续期。
- Cookie、token 与密钥仅驻留内存，不打印、不写入缓存。每日领取为用户主动触发的例外写入，不调用购买、升级或兑换接口。
- `~/Library/Application Support/AgentFleetMonitor/` 保存额度快照、每日状态和任务展示元数据，包括最多 100 字任务标题和 160 字最近活动摘录，不保存完整对话或工具参数；常见密钥格式在摘录中隐藏。额度缓存重启后先标为过期，等待查询确认；每日资格重新向服务器核对。
- 历史 Claude 额度与桌面 hook 适配代码保留，当前 cld 读取使用原生注册表，不安装新 hooks 或访问客户端凭据。

## 开发与文档

项目中的Swift编译缓存可按需清理，当前安装App使用自己的资源。界面检查默认使用临时截图目录，明确需要保存时传入`--output`；回滚App最多保留最近三份，旧记录压缩归档。

- [文档索引](docs/README.md)：现行规则、接入说明与历史归档。
- [本地验证](docs/validation.md)：无需 Xcode 的离线检查、真实查询与验收边界。
- [稳定性规则](docs/reliability-rules.md)：登录来源、权限、错误分类及发布要求。
- [Gemini 桌面接入](docs/gemini-integration.md)：当前账号、令牌授权与验证边界。
- [Antigravity 桌面接入](docs/antigravity-integration.md)：运行中的 App、模型额度与只读边界。
- [界面规范](design/ui-guidelines.md) · [设计资料](design/README.md)。

```text
Sources/
  FleetCore/       数据模型、额度与任务状态
  FleetAdapters/   额度／任务来源适配与每日积分
  FleetProbe/      本机真实数据命令行探针
  FleetCheck/      脱敏样本离线检查
  FleetApp/        SwiftUI／AppKit 菜单栏、卡片、任务和设置
Tests/            脱敏样本与原生检查 fixture
packaging/        构建、打包及无需 Xcode 的检查脚本
docs/             当前接入、规则和验证；archive/ 保存历史
design/           当前界面规范
```


## 说明

本工具只读本机各客户端已有的登录状态与用量接口，不收集、不上传任何数据；接口为各服务未公开的内部接口，服务方调整后适配可能失效。Claude、Codex 等名称与图标归各自权利方所有，本项目与各服务方无关联。

## 许可证

[MIT](LICENSE)
