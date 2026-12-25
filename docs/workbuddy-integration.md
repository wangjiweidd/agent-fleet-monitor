# WorkBuddy 积分接入

整理日期：2026-10-16。默认来源为 Chrome Default 官网会话；余额和每日手动领取使用同一来源，页面及 WorkBuddy 客户端均可关闭。

## 当前实现

- `WorkBuddyAdapter.Source.chrome` 为默认值；不自动回退或混入客户端账号。网页账号与客户端账号可能不同，连接时需确认。
- 读取官网 `session`、`session_2` 及路由 Cookie，通过 Chrome Safe Storage 在内存解密；不输出、不保存凭据副本，不写回浏览器、不自动续期、不跟随重定向。
- 固定官网 `https://www.workbuddy.cn/billing/meter/`：`get-user-resource-summary` 查询余额，`checkin-activity-status` 查询资格；只有卡片按钮可提交 `daily-checkin`。均使用空 JSON，网页请求不套用客户端 bearer 格式。
- 请求使用网页平台标记及当前 Chrome 版本 User-Agent，优先取用户数据目录 `Last Version`，避免安装元数据与运行版本不同步。
- 按响应 `data.Packages` 的剩余容量汇总积分；主卡显示绝对数，不写死余额或用未知总额计算百分比。
- 首次连接可能需要 Chrome Safe Storage 授权。会话过期后在 Chrome 默认用户中登录；无需保持页面打开。

## 故障判断

| 现象 | 处理 |
| --- | --- |
| 钥匙串不可访问或锁屏阻塞 | 区分授权与锁屏问题，不直接要求重新登录 |
| HTTP 401 | 提示“网页请求未通过验证”，核查请求格式和网页实际登录状态；不据此断言客户端退出登录 |
| HTTP 403／429 | 分别视为请求拒绝／限流；429 遵守 Retry-After |
| 网络或响应结构错误 | 保留上次余额及原始时间，报实际原因 |

## 保留的客户端来源

`.desktop` 仅在明确选择时使用 WBIPC 本机连接，要求客户端运行；连接核验文件、socket 权属和对端身份，账号切换撤销连接。不解密或导出客户端 token，不在领取途中重连。

客户端 `workbuddy-desktop.info` 的 `$wbEncrypted/envelope` 依赖定制 Electron 引导材料，不能直接套用 Qoder 的本机凭据读取方式。当前未确认可供第三方在客户端退出后使用的同等授权入口；不能承诺客户端直读已实现。

## 已有验证与缺口

2026-10-14 北京时间 07:27:48，实际安装版写入新的 `workbuddy-web-credits`、`status=ok` 快照，余额 5,191.90；服务器返回今日已领取 100，WorkBuddy 主进程未运行。该历史验收证明当次查询不依赖客户端，不代表今日会话仍有效。本次整理未查询账号。

当次没有提交真实领取，不能把服务器既有“已领取”状态当作本工具新发放成功。真实 UI 读取工具超时，未补充界面截图验收。

相关说明：[每日积分](daily-credits-integration.md) · [稳定性规则](reliability-rules.md) · [完整排查与来源切换历史](archive/workbuddy-history-through-2026-10-14.md)。
