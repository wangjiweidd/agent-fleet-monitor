# 文档索引

整理日期：2026-10-16。日常入口为 [项目说明](../README.md)。现行说明描述当前源码，历史验收仅证明记录时的结果，不能代表今日账号或接口仍正常。

## 当前维护

| 文档 | 用途 |
| --- | --- |
| [稳定性规则](reliability-rules.md) | 固定来源、后台权限、错误分类、数据保留与发布门槛 |
| [验证说明](validation.md) | 编译、离线检查、真实查询及尚未完成的验收 |
| [任务监控](task-monitoring-integration.md) | 两个当前来源（保留 Claude 历史）、14 天筛选、手动清除、hooks 与跳转边界 |
| [WorkBuddy 接入](workbuddy-integration.md) | 当前 Chrome 来源、可选客户端来源与故障判断 |
| [Gemini 接入](gemini-integration.md) | 桌面 App 当前账号、令牌授权、双周期与验证边界 |
| [Antigravity 接入](antigravity-integration.md) | 运行中的桌面 App、模型额度与身份校验 |
| [每日积分](daily-credits-integration.md) | 手动领取规则、请求范围及操作保障 |
| [千问办公当前接入](qwenwork-integration.md) | 本机桌面会话、当前积分余额与签到未接入边界 |
| [界面规范](../design/ui-guidelines.md) | 七来源额度总览、按需详情与默认折叠任务 |
| [品牌说明](../design/brand/README.md) | 当前 C 状态雷达资产与旧版本入口 |

## 历史资料

[归档索引](archive/README.md) 保存启动方案、调研、排查时间线和旧验收；[设计资料索引](../design/README.md) 保存预览和评审截图。旧布局、旧来源及旧任务退出规则均不覆盖当前文档。

维护时优先更新对应现行说明，避免把整段排查日志追加成多个“当前／最新”章节；需要保留的过程放入历史记录。修改接入行为前仍遵循根目录 [开发规则](../AGENTS.md)。
