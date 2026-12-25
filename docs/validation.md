# 本地验证与发布验收

## 2026-12-19 读取失败恢复与诊断（build39）

- 用户截图中的最后成功时间为 Codex 21:40、Gemini 21:41、Antigravity 21:45。旧版只保存成功额度，未保留当时底层错误，因此无法据此确认 Codex／Gemini 故障的具体网络原因；新建探针进程查询两者均成功。用户随后明确确认手动关闭了 Antigravity；该来源依赖运行中的本机服务，关闭时无法读取，后台启动后真实额度查询成功。不能把这次全部异常统一归为登录失效或客户端升级。
- Codex／Gemini 额度改为每次使用新的临时网络会话，保留当前系统代理、原登录来源和内存令牌规则，关闭 Cookie／响应缓存；网络超时、断网、DNS、连接中断、安全连接失败使用固定提示，不输出原始异常或请求。Antigravity 对已知模型配置但无有效额度的返回，先查询现有只读汇总后重读一次，同一身份和端口贯穿请求，重复失败仍不填默认值。
- 最新尝试单独写入 `last-refresh-status.json`，仅记录三个来源的状态、尝试时间、来源和固定提示。成功额度缓存及原始成功时间继续保留；最新尝试不恢复为成功额度，不作为卡片更新时间。
- `swift run fleet-check`、`python3 packaging/check_gemini_oauth.py` 通过。新增 `python3 packaging/check_refresh_recovery.py --build-dir <已构建目录>` 使用临时缓存，确认失败保留额度和时间、诊断独立、重启恢复旧成功、恢复后更新两个文件及网络提示不包含原始错误／URL；不访问真实账号或网络。Antigravity 样本覆盖汇总后仅重读一次与重复失败保留原成功时间。三来源均通过修改后正式适配器的真实查询。
- 23:34:19（上海时间）后台安装并启动 build39；实际 App 的 Codex 在 23:34:22、Antigravity 在 23:34:25、Gemini 在 23:34:27 写入新 `ok`，对应最新尝试记录也为新 `ok`。release 构建、安装／发布包严格签名、ZIP 完整性、两个程序字节匹配通过，原 Gemini 钥匙串助手字节不变，无新增登录或授权。
- build38 已备份，散落回滚 App 保留 build38／37／36；更早回滚已归档并实际解压核对全部文件和签名。当前通过的是此次查询与恢复检查，未模拟真实系统代理切换或承诺长期不再出现网络／内部接口故障。

## 2026-12-19 Antigravity 重置时间短格式（build38）

- 紧凑仪表倒计时改为 `22h 34m`／`1d 2h`／`34m`，单行显示，整小时和整天省略零单位；原始服务器日期保留在悬停和辅助功能标签，估计标志、未知日期和历史日期规则保留。
- 用截图中的 22 小时重置窗口渲染正式 SwiftUI 浅色／深色预览，均为 960 × 484 pt，已确认短倒计时单行完整显示；图片保存在系统临时目录。release 构建、严格签名、ZIP 完整性与安装／发布包程序字节匹配通过。
- 13:05:30（上海时间）后台安装并启动 build38；实际 App 于 13:05:38 取得新 Antigravity `ok`、13:05:41 取得新 Gemini `ok`，原 Gemini 钥匙串助手字节保留，无需新增授权。build37 已备份，散落回滚 App 保留 build37／36／35；build34 已压缩归档并实际解压核对全部文件和签名后移除散落副本。

## 2026-12-19 Antigravity 仅显示模型名（build37）

- 移除两列 Gemini／Claude 分组标题，保留 `Neon • Carbon • Helium • Hydrogen` 和 `Opus 5.5 • Sonnet 5.5`。名称回退同时去除两个品牌前缀；仅改展示，额度、来源与刷新不变。
- 正式 SwiftUI 浅色／深色隔离预览通过，均为 960 × 484 pt，已人工确认没有分组标题；图片保存在系统临时目录。release 构建、严格签名、ZIP 完整性和安装／发布包两个程序字节匹配通过。
- 11:32:42（上海时间）后台安装并启动 build37，实际 App 于 11:32:45 取得新 Antigravity `ok`、11:32:47 取得新 Gemini `ok`；原 Gemini 钥匙串助手逐字节保留，无需新增授权。build36 已备份，散落回滚 App 保留 build36／35／34；build33 已压缩到 `archives/AgentFleetMonitor-build33-20261218-143433.zip`，实际解压核对文件和签名后移除散落副本。

## 2026-12-19 Antigravity 模型名单简称（build36）

- 组内模型名单去掉新版来源名称中的 Gemini 前缀，显示 `Neon • Carbon • Helium • Hydrogen`。保留现有名单顺序、旧版带版本号简称、Claude 名称和既有筛选；原始成员、额度及读取逻辑不变。
- 用真实成员名称和隔离额度渲染正式 SwiftUI 视图，浅色／深色两种布局通过，均为 960 × 486 pt；截图存系统临时目录，已人工确认四个简称及换行。仅检查本次展示改动，未重复整套适配器检查。
- release 构建、实际 App／发布包严格签名、ZIP 完整性与两个程序字节匹配通过。11:20:07（上海时间）安装并后台启动 `/Applications/AgentFleetMonitor.app` 1.0.2 build36；实际 App 在 11:20:08 取得新 Antigravity `ok`，11:20:11 取得新 Gemini `ok`。原 Gemini 钥匙串助手逐字节保留，本次无需重新授权。
- build35 已备份，散落回滚 App 保留 build35／34／33；build32 已归档至 `archives/AgentFleetMonitor-build32-20261205-213210.zip`，实际解压核对全部文件和签名后移除散落副本。当前 App 与 `dist` 均为 build36，历史签名和接口边界仍保留。

## 2026-12-19 Gemini 与 Antigravity 版本兼容修复

- Gemini 1.159.4.1815 登录数据解密与账号核验正常，但二进制中的 scope 字符串移至客户端 ID 后 1,776 字节，旧 512 字节校验拒绝读取。扩至有界的 2,048 字节并增加客户端 ID 唯一校验；原生解码指令、唯一配置候选、账号绑定与内存令牌规则保留，额度 protobuf 解析无需改动。
- Antigravity 2.42.0 已核验本机端口的 HTTPS 握手失败，同一端口的 HTTP 只读额度接口正常。只在 `NSURLErrorSecureConnectionFailed` 后对同一已核验端口及 RPC 重试 HTTP，身份切换、超时和 HTTP 错误不触发降级；同次汇总复用已成功协议，任务摘要共用兼容处理。
- `swift run fleet-check` 全部离线检查通过；新增样本覆盖协议兼容、握手期间身份切换、超时不降级和任务摘要。`python3 packaging/check_gemini_oauth.py` 通过，覆盖新旧字符串布局、范围边界、重复客户端、解码指令、截断、越界及歧义候选。构建使用系统临时目录中的独立 Swift scratch path，保留项目历史产物。
- 正式适配器真实探针：Antigravity 10:32:02（上海时间）取得 8 项模型额度与 2 组双周期额度；Gemini 10:32:28 取得两个周期；Antigravity 同时取得 3 条空闲任务摘要。未读取完整对话或触发生成接口。
- 已安装 `/Applications/AgentFleetMonitor.app` 1.0.2 build 35，release 构建及安装包／实际 App 深层签名校验通过。实际 App 在 10:35:55 写入 Antigravity `ok` 快照，在 10:35:58 写入 Gemini `ok` 快照；10:36:34 新任务缓存含 3 条 Antigravity 空闲摘要。只在后台重启监控 App，Gemini 钥匙串助手与安装前逐字节一致，本次无需重新连接授权。
- 当前 `dist/AgentFleetMonitor.app` 与 zip 已更新，ZIP 完整性及两个程序与安装版逐字节匹配检查通过。安装前备份 build 34，散落回滚 App 保留 build 34／33／32；build 31 已归档至 `archives/AgentFleetMonitor-build31-20261204-203857.zip`，实际解压核对全部文件哈希和签名，可恢复。临时签名与内部接口的长期维护边界仍存在，不将一次成功视为永久稳定。

无需安装完整版 Xcode；以下检查使用 Swift 命令行工具、Python 与脱敏样本。按改动范围选择检查，不必每次全部执行。

## 编译和离线检查

```bash
cd ~/projects/agent-fleet-monitor
swift build
swift run fleet-check
```

| 修改范围 | 对应检查 |
| --- | --- |
| Claude 原生会话 | `python3 packaging/check_claude_session.py` |
| Gemini 桌面额度 | `swift run fleet-check`、`python3 packaging/check_gemini_oauth.py`，再验证真实查询与安装版时间戳 |
| Muse 网页额度／接口发现 | `rtk swift run fleet-check`、`rtk python3 packaging/check_muse_discovery.py`，再验证 Muse 真实查询和安装版新成功时间 |
| Antigravity 桌面额度／任务 | `rtk swift run fleet-check`、`rtk swift run fleet-probe antigravity`、`rtk swift run fleet-probe antigravity-tasks`，再验证安装版新成功时间和新任务缓存 |
| 千问办公桌面额度 | `swift run fleet-check`、`swift run fleet-probe qwenWork`，再验证安装版新成功时间；签到未接入 |
| 每日积分 | `python3 packaging/check_daily_credits.py` |
| WorkBuddy 客户端桥接 | `python3 packaging/check_workbuddy_bridge.py` |
| 菜单栏额度与异常显示 | `python3 packaging/check_menu_bar.py` |
| 设置、悬浮窗和弹窗生命周期 | `python3 packaging/check_windows.py` |
| 全部额度、常驻领取与折叠／展开任务布局 | `python3 packaging/check_popover_layout.py` |
| 任务读取、hooks、筛选和清除 | 先 `swift build --product fleet-probe`，再 `python3 packaging/check_tasks.py` |
| 任务点击、App 深链与 CLI 窗口定位 | 先 `rtk swift build --product fleet-monitor`，再 `rtk python3 packaging/check_task_navigation.py` |

离线检查不访问真实账号；窗口检查使用隔离测试视图和偏好设置。传统 `swift test` 在当前机器仍缺少 XCTest 所需环境，不能把未执行的 XCTest 写成通过。

## 真实查询与 App 验收

1. 仅验证本次修改的来源。`swift run fleet-probe` 读取本机真实数据，打印不含凭证的快照 JSON；输出仍包含个人额度信息，不应公开粘贴。
2. 构建调试预览：`bash packaging/preview.sh`，再 `open -n .build/preview/AgentFleetMonitor.app`。菜单栏 App 启动后通过状态栏入口查看，不以裸命令输出判断界面成功。
3. 发布包使用 `bash packaging/package.sh`。安装后核对实际 App 新写入的成功时间戳和来源，不能用旧缓存或探针成功代替。
4. UI 修改检查浅色、深色、低额度、错误和减少透明度状态。离屏渲染只能验证布局；实际点击、焦点与背景折射另行验收。
5. 领取验证必须区分“状态查询已领取”与“本次提交并新发放”；超时后只读确认，不为测试重复提交。

## 2026-11-08 终端任务接入

2026-11-08 本机终端任务接入验收：

- `packaging/check_tasks.py` 通过，覆盖独立 cay 数据目录、同目录两个 cld 会话、PID 复用／消失、有限增量摘录、敏感内容隐藏、既有 hooks 保留和旧缓存兼容。
- `swift run fleet-check` 和 `packaging/check_menu_bar.py` 通过；Claude 额度仍未重新启用。
- 已安装 `/Applications/AgentFleetMonitor.app` 1.0.1。实际 App 在 16:12:46 写出的新任务缓存包含 2 个 cld 会话、150 条 cay 历史及默认 Codex 数据；当前 cay 进行中，cld 分别为进行中和等待输入。两个 cld 的会话 ID、PID 6283/9751 与终端 ttys000/ttys002 均吻合现有 iTerm 进程，用户同时提供了真实任务卡片截图。
- 原始终端编号在卡片中显示为“终端 1”“终端 3”。终端记录不使用桌面深链；直接定位 iTerm 窗口尚未接入。

## 2026-11-08 单排额度与任务扩容

- 五个额度来源在一排，面板宽 820 pt；Codex 列宽为其余来源的两倍。任务四列三排，每页 12 条。
- `packaging/check_popover_layout.py` 通过，正式原生视图搭配隔离样本覆盖浅色、深色、低额度、错误和待领取状态。正常尺寸 820 × 638 pt，错误态 820 × 664 pt。人工查看浅色、深色、错误态，长积分数完整可见；[截图与评审](../design/reviews/2026-11-08-single-row/README.md) 不代表真实额度。
- `packaging/check_windows.py` 通过，覆盖弹窗关闭／重开、完整按钮点击区域、设置隔离与固定悬浮窗恢复。
- 安装核对发现裸 `claude` 进程名的前导列对齐空格会导致新会话漏读；已修复。新增 `ps` 原生格式回归检查及既有 `packaging/check_tasks.py` 全部通过；本机 `fleet-probe task-status` 查询确认新会话可识别。
- release 构建与包签名验证通过。最终安装 `/Applications/AgentFleetMonitor.app` 1.0.1 build 5，17:10:36 重启；实际 App 在 17:12:03 写出的新任务缓存包含三个 cld 会话（PID 9751、33254、34381，终端 ttys002、ttys003、ttys000）和 150 条 cay、150 条默认 Codex 数据。两个裸进程名的新会话均已读到；会话数量和状态会随用户终端变化。
- 更新前已备份本地 App；本次只重启监控 App，没有停止用户终端任务或重置偏好。
- 本轮未切换系统减少透明度偏好，也未实测安装版桌面折射与外部点击；原生离屏布局和窗口事件 fixture 的结果不代替这些检查。

## 2026-11-22 Gemini 桌面额度接入

- `fleet-check` 全部通过，其中 Gemini 22 项覆盖当前账号、加密校验、令牌权限和内存复用、0–1 比例转百分比、来源文件不改写、403 保留数据及 429 冷却。独立 `packaging/check_gemini_oauth.py` 通过，使用合成数据验证原生客户端配置读取的边界。
- 菜单栏、浮层布局及窗口检查通过；Gemini 与 Codex 双周期并排，六个来源同排。浅色、深色和低额度尺寸 1080 × 638 pt，错误态 1080 × 664 pt；这些 UI 样本是隔离数据，不代表真实账号。
- 正式适配器的真实令牌及额度查询均 HTTP 200，只请求桌面 App 已授予的 `auth/assistant`；真实返回的比例与剩余数量、上限口径已核对。
- release 打包和签名验证通过，已安装 1.0.2 build 7。实际 `/Applications/AgentFleetMonitor.app` 在 2026-11-22 18:18:00（上海时间）写入新的 Gemini `ok` 快照，来源 `gemini-desktop-usage`，5 小时与周周期齐全。安装前已备份，仅重启监控 App；钥匙串助手字节未变且可静默读取。
- 临时签名、客户端内部格式及接口仍有维护边界；本次未另行实测安装版桌面折射或外部点击，历史缺口继续保留。

## 2026-11-22 Gemini 当前任务接入

- `fleet-check` 全部通过，新增22项Gemini任务检查覆盖Agent会话筛选、明确状态和最新轮次标记、活动超时、非法ID／时间、标题隐私、改名与结束状态缓存、账号隔离、只读接口、令牌复用、来源文件不改写、403与429。
- `packaging/check_tasks.py` 和 `packaging/check_windows.py` 通过。Gemini查询有独立循环，不阻塞本机来源；查询等待期间每5秒核对本机账号绑定，变更时先隐藏旧账号任务。
- 正式读取器真实查询成功，最初8条Agent会话中有6条近期已完成任务。实际最终安装版1.0.2 build 8在2026-11-22 22:10:28（上海时间）写入新的`gemini-desktop-tasks`记录：历史8条、当前列表6条，其中1条进行中、5条已完成。验证只输出数量、状态及时间，不打印真实标题或正文；状态会随任务变化。
- 最终包与安装版签名通过，主程序与发布包字节一致；Gemini钥匙串助手字节未变。安装版额度同时取得新的`ok`快照，已确认任务标题有界且任务缓存不含对话正文。更新前备份保留，只重启监控App。
- Gemini具体会话跳转尚未接入；本轮未为验证而生成、恢复、取消或停止任何来源任务。其他历史缺口继续保留。

## 2026-11-23 Antigravity 与额度优先界面

- `fleet-check` 158项通过，新增Antigravity29项覆盖真实零、字段缺失、越界、重置时间、服务声明档位分组、重复模型、停用模型、进程环境与环回监听、查询中身份切换、403／429及原始成功时间保留。检查仅使用离线样本。
- 正式Antigravity探针成功查询当前桌面账号，23个可用模型按已声明且数据相同的思考档位整理成9项。未兑换OAuth、写入客户端登录文件或请求模型生成／任务修改。
- 按用户确认的“额度优先，任务收起”使用impeccable distill指引精简整体界面：7来源统一总览、按需额度详情、默认折叠任务；任务展开三列四排，每页12条。每日积分领取在对应详情，可领取时总览提示。
- 原生布局覆盖浅色、深色、低额度、错误、明细、满页任务、空态和加载态。常规首页1080×299pt，明细1080×518pt，明细与12条任务同时展开1080×788pt。原生鼠标事件验证来源详情开合、任务折叠／展开和近期范围切换；窗口生命周期检查通过。[隔离截图与评审](../design/reviews/2026-11-23-antigravity/README.md)不代表真实账号数据。
- release包和安装版签名通过；已安装`/Applications/AgentFleetMonitor.app` 1.0.2 build9，主程序与发布包字节一致。实际App于2026-11-23 21:50:02（上海时间）写入新的`antigravity-desktop-local`、`ok`快照，9项齐全且晚于本次启动；Gemini同时为`ok`。
- 旧版备份位于`.build/backups/AgentFleetMonitor-build8-20261123-214958.app`。本次只重启监控App；固定路径Gemini钥匙串助手字节未变，未再请求授权。系统减少透明度／动态效果未通过改动用户全局设置进行实测，安装版屏幕外部点击和折射的历史验证缺口继续保留。

## 2026-11-23 App 独立分组修正（build10）

- 用户否定build9的平铺观感和来源分组。本轮按impeccable layout修正：七个App独立卡片，明确间距与轮廓，名称／数字／周期统一排列，双周期在同一卡片内并排；移除额度外层大卡，保留额度优先、任务折叠及按需详情。
- 原生布局检查通过，覆盖浅深色、双周期同时100%、长积分、低额度、历史错误值、全部模型明细、满页任务、空态和加载态。普通首页1080×287pt，来源详情1080×525pt，详情与12任务同时展开1080×795pt。原生鼠标事件确认详情开合、任务展开和近期范围切换。[本轮截图](../design/reviews/2026-11-23-app-boundaries/README.md)为隔离示例。
- release构建、包和安装版签名通过，已安装1.0.2 build10，主程序与发布包一致；Gemini钥匙串助手字节未变。实际App在2026-11-23 22:11:40（上海时间）写入新Antigravity成功快照，9项齐全且晚于本次启动。
- 旧版备份为`.build/backups/AgentFleetMonitor-build9-20261123-221137.app`，只重启监控App。本轮仅修改展示，没有改动额度适配器、登录或任务保留规则；系统偏好和安装版屏幕外部点击等历史验证边界继续保留。

## 2026-11-23 完整额度与常驻领取（build11）

- 用户进一步否定 build10 的过度精简；恢复 Codex／Gemini 全部周期、Antigravity 更宽卡片内全部9项模型与各自重置时间，积分领取按钮常驻。删掉冗余提示和折叠额度详情，任务仍默认收起，展开四列三排12条。build9／10 截图是历史结果，不再代表当前规范。
- 原生10场景全部通过；浅深色、低额度、空任务、加载和领取状态1080×556pt，历史错误597pt，12任务736pt，长模型名和12任务799pt。原生鼠标事件确认任务展开、切换近期和收起。机械扫描无发现，批量查看浅深色及边界截图。[完整额度评审](../design/reviews/2026-11-23-visible-quotas/README.md)全部是隔离示例。
- 每日积分已有离线检查通过：资格、活动窗口、促销排除、异常格式、手动触发、重复点击、账号固定、超时确认、拒绝与跨轮活动。截图测试禁止提交，未因UI验收实际领取积分。
- Swift编译、release打包、包与安装版签名通过。已安装1.0.2 build11，主程序与发布包一致，Gemini钥匙串助手字节未变。22:39:38（上海时间）只重启监控App，实际App在22:39:42–22:39:49取得七个来源新的ok快照；Codex／Gemini各两周期，Antigravity九项齐全，均晚于本次启动。
- build10备份位于`.build/backups/AgentFleetMonitor-build10-20261123-223938.app`。额度适配器、登录和积分领取逻辑未改；历史系统偏好、实际新发放与安装版屏幕外部点击的验证边界继续保留。

## 2026-11-24 仪表、毛玻璃与 Antigravity 任务（build13）

- Codex／Gemini 改为并排双周期圆弧仪表，百分比、周期和各自重置时间默认可见；Muse／Grok Bot 单周额度去进度条，积分领取常驻。原生毛玻璃和各 App 独立色调恢复。
- 按用户明确选择，Antigravity 首页仅7个基础模型，隐藏两个 Orchestrator 入口；原始快照仍保留9项。不按模型系列分栏、不合并同数值的不同模型。
- Antigravity 只读任务摘要接入，新增26项离线检查及真实查询通过；独立30秒循环不阻塞本机来源。3条空闲根会话进入近期，不伪造成进行中或已完成。
- 修复任务标题行点击范围，并让透明窗口引用视图与原生背景透传点击。原生事件检查覆盖空白区域、箭头、计数的反复开合和近期范围切换。11场景通过：常规1080×520pt，历史错误550pt，12活跃任务700pt，长模型名与12任务793pt。[隔离截图与评审](../design/reviews/2026-11-23-model-dials/README.md)不代表实际账号。
- `packaging/check_tasks.py`、`packaging/check_windows.py` 和 `git diff --check` 通过。窗口 fixture 按真实额度视图定位弹窗，并在测试进程内保留排队模拟事件的局部坐标；生产关闭逻辑未因此改动。
- release构建、包与安装版签名校验通过，主程序字节与发布包一致。已安装1.0.2 build13，2026-11-24 00:17:02（上海时间）只重启监控App；build12备份为 `.build/backups/AgentFleetMonitor-build12-20261124-001702.app`。Gemini钥匙串助手SHA256保持 `fe46cebfe0a2d0637931804326d9e86a0d5d7a4521f67a94b4e44ec51d2added`。
- 实际App在00:17:05–00:17:07取得Codex、Gemini、Antigravity新的成功额度；Antigravity9项原始数据齐全。00:17:16之后新任务缓存包含3条 `antigravity-desktop-tasks` 空闲记录，近期选择已入列，标题有界。服务原始活动时间仍保留，未伪造为启动时间。
- Muse、Grok Bot、WorkBuddy、Qoder尚未确认本次启动后的新成功快照，保留历史数据；不将旧缓存算作本轮验收成功。未为了验收领取积分、生成／恢复／取消任务或更改源App登录。
- 实际桌面透景截图因没有既有屏幕录制权限而跳过；未改系统减少透明度／动态效果偏好，安装版屏幕外部点击与实际桌面模糊的历史边界继续保留。

## 2026-11-24 鲜亮配色（build14）

- 用户希望整体更鲜亮、活泼；按 impeccable colorize 提高清透白色表面与背景的明亮感，加强靛紫、青、蓝、粉紫、薄荷绿和暖橙来源色。深色数字与次要文字提高明度，减少灰色叠层。领取按钮采用实色底，浅色白字／深色墨色字；领取中保持同样清晰的文字对比。
- 只改颜色与相关呈现，不更改额度／任务来源、登录、刷新或领取提交。既有双周期仪表、模型名称和各自reset、单周无进度条、领取常驻及任务反复开合保留。
- 原生14场景通过，补充深色低额度、错误与领取中；任务箭头、计数、空白区域反复开合及近期切换通过。常规1080×520pt，浅深色错误550pt，12活跃任务700pt，长模型名与12任务793pt。浅深色和边界图已人工查看。[本轮评审](../design/reviews/2026-11-24-vivid-color/README.md)使用隔离样本。
- 原生PNG的代表性色对计算通过：主要数字最低3.89:1，正文／次要文字最低5.76:1，领取按钮最低5.63:1，模型数字与错误／警戒小字最低4.63:1。具体采样方法与限制见本轮contrast.json；这不能替代任意桌面背景下的实际模糊和对比检查。
- release构建、包与安装版签名、主程序与发布包字节一致、`git diff --check`通过。已安装1.0.2 build14，2026-11-24 07:37:42（上海时间）只重启监控App；build13备份为 `.build/backups/AgentFleetMonitor-build13-20261124-073742.app`。固定Gemini钥匙串助手字节未变。
- 实际App在07:37:45–07:37:53取得七来源新的ok额度快照，晚于本次启动；Antigravity当前原始11项、过滤3项编排后8项额度，未为配色修改来源分组或猜测共享额度；新任务缓存仍有3条idle记录。此前build13安装时未确认的四来源新成功缺口在本次七来源验收中已确认恢复。
- 未提交每日领取或生成／恢复／取消源任务；未改系统偏好。实际桌面透景截图因无既有屏幕录制权限跳过；原有安装版屏幕外部点击和实际桌面模糊等验证边界继续保留。

## 2026-11-24 重置时间去重与增强毛玻璃（build15）

- Antigravity 按精确重置时间与估计标志整理显示；多个模型共享一个时间标题，完整模型名和独立百分比逐项保留。独有时间仍显示在对应模型下，未知时间不作为共享时间。不按模型系列、同值百分比或相似名称合并额度，既有 Orchestrator 展示筛选保留。
- 按 impeccable layout／colorize 加强青、紫、蓝、粉、薄荷与暖橙表面色；表面色与文字强调色分开。外层白色遮罩由50%降至12%，卡片遮罩由72%／56%降至35%／22%，采用 regularMaterial 配合原生 behindWindow 模糊和高光边缘。减少透明度时的实色回退保留。本轮试用的 Liquid Glass 在离屏检查中丢失内容，最终发布未采用该实现。
- 15个原生布局场景、任务箭头／计数／空白处反复开合、近期切换及窗口生命周期检查通过；精确时间、相差0.25秒、估计标志、未知时间和独立百分比边界通过。常规1080×525pt，8模型／2重置时间1080×520pt，浅深色错误569pt，12活跃任务705pt，长模型名与12任务793pt。[本轮评审](../design/reviews/2026-11-24-reset-glass/README.md)为隔离示例。layout detector 无发现，`git diff --check`通过。
- 26组代表性色对通过，主要数字最低4.08:1，小字／模型值最低4.69:1，领取按钮最低5.63:1。具体采样和边界见评审 contrast.json；离屏图不能证明实际桌面背景上的模糊效果和任意背景下的对比。
- release打包、包与安装版签名校验通过；已安装1.0.2 build15，主程序与发布包字节一致。2026-11-24 08:20:03（上海时间）只重启监控App；build14备份为 `.build/backups/AgentFleetMonitor-build14-20261124-082003.app`，验收记录为 `.build/ui-reset-glass-install-marker.json`。固定Gemini助手SHA256仍为 `fe46cebfe0a2d0637931804326d9e86a0d5d7a4521f67a94b4e44ec51d2added`。
- 实际App在08:20:06–08:20:12取得七来源新的ok额度快照，均晚于启动。Antigravity原始11项，既有编排筛选后8项，精确reset分为5项和3项两组；只去重时间文案，额度仍独立。08:20:27新任务缓存包含3条 `antigravity-desktop-tasks` 记录，当时2条idle、1条running；服务原始活动时间保留，状态和数量可随来源变化。
- 只改呈现，不修改来源登录、刷新或领取行为；未提交积分领取或生成／恢复／取消源任务。未改系统减少透明度／动态效果偏好；实际桌面透景截图因无既有屏幕录制权限跳过，历史安装版屏幕外部点击和实际桌面模糊验证边界继续保留。

## 2026-11-24 Antigravity 独立周额度（build16）

- 用户提供的App面板显示模型组的独立周／5小时额度；在本机2.34.0发现并只读核验 `RetrieveUserQuotaSummary`，HTTP200返回两组、四个周期窗口。原 `GetUserStatus` 的每模型 `quotaInfo` 确实只有一个比例／下一次reset；新的周比例和周日期来自汇总接口，未由模型值或当前时间推算。
- 汇总请求复用已核验的本机服务身份、环回端口与现有CSRF，请求体 `{"request":{},"forceRefresh":true}`；不兑换OAuth、回写凭据或修改源任务。解析服务声明的组和周期，将 `quotaGroups` 与每模型 `windows` 独立保存。两个查询全部成功且身份未变才记录新的成功时间；周查询失败保留完整旧数据，重启恢复保留组周期，旧缓存无新字段仍兼容。
- 卡片上方每个声明模型组一行展示周／5小时比例和独立reset，下方保留完整模型明细与共享时间标题。独有模型reset与数字上下对齐，长名称仍换行；保留build15鲜亮毛玻璃、领取常驻和任务默认收起。菜单栏将周窗口纳入最低额度判断，周用尽时显示“周 0%”。
- 206项离线检查通过，Antigravity额度51项（新增22项周期／缓存／第二请求边界）；菜单栏回归及原生窗口生命周期检查通过。18个布局场景和任务反复开合／近期切换通过：普通1080×582pt，8模型／2reset562pt，浅深色错误626pt，12活跃任务762pt，长模型名与12任务780pt。浅深色、周用尽和长名称截图已人工查看；[本轮评审](../design/reviews/2026-11-24-antigravity-weekly/README.md)为隔离样本。9组新增文字色对最低4.63:1，layout detector无发现，`git diff --check`通过。
- release打包、包与安装版签名通过，主程序与发布包一致；已安装1.0.2 build16，2026-11-24 08:41:29（上海时间）只重启监控App。build15备份 `.build/backups/AgentFleetMonitor-build15-20261124-084129.app`，安装记录 `.build/antigravity-weekly-install-marker.json`；固定Gemini助手字节未变。
- 实际安装版08:41:40写入新的Antigravity `ok` 快照，来源 `antigravity-desktop-local`：两组各周／5小时窗口、四个服务给出的reset齐全；11项原始模型额度、8项首页可见、两个模型reset组（5／3项）保留。08:44:05任务缓存含5条 `antigravity-desktop-tasks` idle记录；数量与状态随源任务变化。Codex／Gemini也取得本次启动后的新成功快照。
- Muse、Grok Bot、WorkBuddy、Qoder仍保留08:40的成功缓存，尚未确认本次启动后的新采样；不把旧缓存或独立探针算作安装版新成功。本轮没有修改这些来源或登录逻辑。未提交积分领取或生成／恢复／取消源任务；未改系统偏好，实际桌面透景因无既有屏幕录制权限跳过。

## 2026-11-24 Antigravity 重复信息精简（build17）

- 按用户截图反馈与 impeccable distill 指引，有服务声明的 `quotaGroups` 时只展示 Gemini、Claude／GPT 两组，各组周／5小时并排；四个比例与各自reset各显示一次，移除首页重复的逐模型表。没有组汇总的旧缓存仍显示原模型表。每模型 `windows` 继续读取和缓存，菜单栏最低额度判断保留，不猜模型与额度池映射。
- 保留鲜亮原生毛玻璃、其他来源额度、常驻领取及任务默认收起。本轮只改展示，未修改适配器、登录、刷新、领取或来源任务；未重复执行build16的206项适配器离线检查。
- 19个原生布局场景、任务箭头／计数／空白区域反复开合、近期范围切换及 `packaging/check_windows.py` 全部通过。普通／浅深色／周用尽／缺reset1080×520pt，错误1080×546pt，12任务1080×700pt，旧缓存1080×525pt，旧缓存长模型名与12任务1080×793pt。浅深色和周用尽图已人工查看，layout detector无发现；[本轮评审](../design/reviews/2026-11-24-antigravity-distill/README.md)为隔离示例。
- 9组局部文字对比度通过：24pt数字最低4.99:1，小字最低6.77:1；采样位置与限制见评审contrast.json。实际桌面透景因没有既有屏幕录制权限而跳过，未改系统偏好；离屏结果不代表任意桌面背景的模糊和对比。
- release打包、发布包与安装版签名校验、主程序与发布包一致及 `git diff --check` 通过。已安装 `/Applications/AgentFleetMonitor.app` 1.0.2 build17，2026-11-24 21:39:50（上海时间）只重启监控App，验收确认单实例。build16备份 `.build/backups/AgentFleetMonitor-build16-20261124-213950.app`，安装记录 `.build/antigravity-distill-install-marker.json`；固定Gemini助手字节未变。
- 实际安装版21:39:57取得新的Antigravity `ok`：两组各周／5小时、四个官方reset齐全，11项原始模型仍保留。21:41:14新任务缓存包含5条 `antigravity-desktop-tasks`（4idle、1running），数量和状态随来源变化。Codex／Gemini于21:39:56–21:39:59取得启动后的新成功额度。
- Muse、Grok Bot、WorkBuddy、Qoder在本次验收窗口内仍使用21:38的成功缓存，未确认build17启动后的新成功。build16在21:33:02–21:33:51已实际确认七来源后续新ok，早晨四来源未确认缺口已恢复；本次仍不把旧缓存算作安装后新采样。未领取积分或生成／恢复／取消来源任务；其他历史验证边界继续保留。

## 2026-11-24 Antigravity 组内模型名（build18）

- 按用户要求，组标题下以11pt次要文字露出模型名单，间隔点分隔、自动换行，沿用既有 Orchestrator 筛选；每组周／5小时比例和reset仍各显示一次。成员来自本机 `RetrieveUserQuotaSummary` 组description的明确 `Models within this group:` 名单，存为可选 `modelNames`；不按模型名前缀或相同数值推测归属，未识别说明不生成名字也不丢弃有效额度。旧组缓存缺名单、旧缓存缺组均兼容。
- 209项离线检查通过，新增3项覆盖来源成员与完整名称去重、异常说明不丢额度、旧组缓存；缓存往返与失败保留既有检查同时通过。正式适配器真实查询成功：两组11个声明成员、周／5小时与四个官方reset齐全，只打印数量和结构，未输出个人额度或凭据。
- 22个原生布局场景、任务箭头／计数／空白区域反复开合、近期切换、窗口生命周期检查通过。常规／浅深色／周用尽／缺reset1080×546pt，错误1080×590pt，12任务1080×726pt；长成员与12任务同开1080×782pt，旧组无名单1080×520pt，旧缓存无组1080×525pt，旧缓存长模型与12任务1080×793pt。浅深色和长成员边界已人工查看；[本轮评审](../design/reviews/2026-11-24-antigravity-members/README.md)使用隔离样本。
- 新增模型名4组局部对比度通过，最低5.70:1；layout detector无发现，`git diff --check`通过。实际桌面透景因没有既有屏幕录制权限而跳过，未改系统减少透明度／动态效果偏好；历史实景验证边界保留。
- release打包、发布包／安装版签名、主程序与发布包字节一致通过，已安装 `/Applications/AgentFleetMonitor.app` 1.0.2 build18，2026-11-24 22:03:52（上海时间）只重启监控App，确认单实例。build17备份 `.build/backups/AgentFleetMonitor-build17-20261124-220351.app`，安装记录 `.build/antigravity-members-install-marker.json`；固定Gemini助手字节未变。
- 实际安装版22:04:12写入新的 `antigravity-desktop-local`、`ok` 快照：Gemini声明8名，沿用编排筛选后显示5名；Claude／GPT声明并显示3名，两组各周／5小时、四官方reset齐全，11项原始模型额度保留。其他来源与任务不属于本轮新采样验收范围；登录、刷新、领取及来源任务行为未改，未实际领取积分或生成／恢复／取消来源任务。

## 2026-11-24 指定模型名隐藏（build19）

- 按用户指定，Antigravity的成员名单与无汇总旧缓存模型表隐藏 Gemini 4 Argon、Gemini 3.8 Flash，完整名称匹配不区分大小写及首尾空白；Orchestrator筛选保留。只修改展示，原始成员／模型额度、两组周／5小时及reset、菜单栏判断不变。
- 22个现有原生布局场景及任务反复开合／近期切换通过，浅深色截图已人工查看，`git diff --check`通过。尺寸沿用build18，长成员＋12任务782pt，旧模型长名称＋12任务793pt。本轮未新增测试或重复适配器／窗口完整检查；209离线、窗口与对比度为build18已执行结果。[筛选评审](../design/reviews/2026-11-24-antigravity-members-filter/README.md)使用隔离模型名字，不将该截图当作指定名称筛选的直接证据。
- release打包、发布包／安装版签名及主程序字节一致通过，已安装 `/Applications/AgentFleetMonitor.app` 1.0.2 build19，2026-11-24 22:07:00（上海时间）只重启监控App，确认单实例。build18备份 `.build/backups/AgentFleetMonitor-build18-20261124-220659.app`，安装记录 `.build/antigravity-members-filter-install-marker.json`；固定Gemini助手字节未变。
- 安装版22:07:05取得新的Antigravity `ok`：原始11模型、Gemini组8个声明成员／筛选后3个可见名字，Claude／GPT组3个名字，两组四周期和四官方reset齐全。实际可见的Gemini名字为Gemini 4 Neon、Gemini 4 Carbon、Gemini 4 Hydrogen。可见名单由安装版新缓存与已发布的筛选规则核对，未抓取实际桌面截图；其他来源与任务未作为本轮新采样验收。未修改登录、刷新、领取或来源任务行为，历史实景验证边界保留。

## 2026-11-24 Antigravity 小圆环（build20）

- 按用户纠正，将两组的周／5小时读数落实为每组两个68pt圆弧仪表，复用原有组件并保留Codex／Gemini的78pt尺寸。每组左侧组标题和模型名单，右侧两个圆环，19pt百分比在环内、10pt周期与各自reset在环下；每个比例和时间各出现一次。模型名单、两个指定名字与Orchestrator筛选、旧组／旧模型缓存回退保留。
- 22个原生布局场景、任务箭头／计数／空白区域反复开合、近期切换、`packaging/check_windows.py` 通过。常规／浅深色／周用尽／缺reset／旧组无名单1080×548pt，错误1080×592pt，12任务1080×728pt，长成员与12任务1080×732pt，旧模型长名称与12任务1080×793pt。浅深色、周用尽和长成员与12任务截图已人工查看；[本轮评审](../design/reviews/2026-11-24-antigravity-dials/README.md)为隔离数据。
- 12组局部文字对比度通过，19pt数字最低4.43:1、小字最低5.99:1，layout detector无发现，`git diff --check`通过。只改展示，未重复209项适配器离线检查；实际桌面透景仍因无既有屏幕录制权限跳过，系统偏好未改。
- release打包、发布包／安装版签名和主程序字节一致通过，已安装 `/Applications/AgentFleetMonitor.app` 1.0.2 build20，2026-11-24 22:28:20（上海时间）只重启监控App，确认单实例。build19备份 `.build/backups/AgentFleetMonitor-build19-20261124-222820.app`，安装记录 `.build/antigravity-dials-install-marker.json`；固定Gemini助手字节未变。
- 安装版22:28:23取得新的Antigravity `ok`：两组各周／5小时、四官方reset齐全，Gemini声明8名／筛选后3名，Claude／GPT3名，11项原始模型保留。其他来源与任务未作为本轮新采样验收；来源、登录、刷新、领取及来源任务行为未改，未实际领取或生成／恢复／取消任务。隔离圆环截图与安装版新数据分别验收，历史实景验证边界保留。

## 2026-11-25 Antigravity 周期顺序与简称（build21）

- Antigravity两组统一为左侧5小时、右侧周额度。成员名单按用户指定顺序简化为 `Carbon • Neon • Hydrogen` 和 `Opus 5.5 • Sonnet 5.5 • GPT-OSS 120B`；来源未声明的成员不补造，原始名字／额度／reset和已有筛选保留。
- 22个现有原生布局场景与任务反复开合／近期切换通过。仅将来源声明的名字用于隔离fixture，比例与reset仍是隔离样本；浅深色截图已查看，简称完整显示，所有双周期位置一致。普通首页1080×548pt，长成员＋12任务732pt，旧模型＋12任务793pt。截图与本次fixture位于 `.build/antigravity-display-20261125-103637/`。
- debug／release编译、发布包／安装版签名、主程序字节匹配、plist格式与diff检查通过；已安装1.0.2 build21，10:41:28（上海时间）只重启监控App，确认单实例。build20备份 `.build/backups/AgentFleetMonitor-build20-20261125-104128.app`，固定Gemini助手字节未变，安装记录 `.build/antigravity-display-20261125-103637/install-marker.json`。
- 实际安装版10:41:30取得新的Antigravity `ok`：两组四窗口、四官方reset、11原始模型齐全。本轮仅改显示，未重复209项适配器离线或窗口完整检查；实际桌面透景因无既有屏幕录制权限未截图，历史验证边界保留。

## 2026-11-25 周期圆环与 Muse 读取恢复（build22）

- 所有双周期仪表统一为左侧5小时连续圆弧、右侧周7段圆弧，复用同一组件，保留78pt／68pt尺寸、来源颜色、百分比和独立reset。Antigravity的指定简称／顺序及模型筛选保留；单周卡片仍显示数字与reset。22个现有原生布局场景和任务反复开合／近期切换通过，浅深色与周用尽截图已查看；[本轮评审](../design/reviews/2026-11-25-quota-periods/README.md)使用隔离额度／时间和来源声明的模型名字。
- Muse网页仍返回HTTP200、现有会话可用，但新版脚本移至 `/_next/static/immutable/chunks/`，旧发现器只认 `/_next/static/chunks/`，导致提取0脚本。现兼容同域的两个静态目录，继续仅识别只读 `fetchSubscriptionAction`，不硬编码新action ID。发现阶段保留HTTP401／403／429、网络、无效响应和真正缺接口的不同原因；仅真正缺接口进入发现冷却。未切换登录来源或改写客户端凭据。
- 210项离线检查通过，新增immutable目录与静态边界回归；`packaging/check_muse_discovery.py` 的8个隔离场景覆盖HTTP失败、只读发现成功、缺接口、无效响应与断网。正式Muse探针11:23:14成功读取周额度与额外额度；此结果与后续App验收分别记录。机械扫描无发现，debug／release、plist格式、发布包与安装版签名／主程序字节匹配、diff检查通过；编译中的旧钥匙串API弃用警告保留。
- 已安装1.0.2 build22，11:30:26（上海时间）只重启监控App，确认单实例。实际安装版Muse于11:30:49取得新的 `muse-subscription-api`、`ok`，周额度与额外额度齐全；Antigravity于11:30:28新 `ok`，两组四窗口／四官方reset与11原始模型保留。build21备份 `.build/backups/AgentFleetMonitor-build21-20261125-113026.app`，固定Gemini助手字节未变；安装记录 `.build/quota-periods-muse-20261125-110205/install-marker.json`。
- 本轮未改窗口逻辑、字号或颜色，不重复窗口完整检查或旧对比度采样；实际桌面透景因无既有屏幕录制权限未截图。其他来源未作为本轮新成功采样验收，历史验证边界保留。

## 2026-11-25 视觉层次加强（build23）

- 按「整体视觉有些单薄」的反馈，加强卡片来源底色、渐变高光、圆环厚度和主要读数字重。Codex／Gemini圆环为78pt／7pt线宽／24pt粗体数字，Antigravity为68pt／6pt／21pt；左5小时连续、右周7段及指定模型简称／顺序保留。单周百分比34pt、积分29pt、App名称14pt、品牌20pt，均为粗体；周期11pt，reset仍各自显示一次。
- 本任务最后一轮22个原生布局场景、任务反复开合／近期切换和1个隔离减少透明度场景通过；38处局部文字对比度全部通过，主要数字最低3.65:1、小字最低4.88:1。浅色异常提示已补足对比度。恢复时核对全部FleetApp源码与最后通过检查的隔离副本一致，保留原检查输出和源码指纹；本次机械扫描无发现。常规1080×550pt、错误1080×594pt、长成员与12任务1080×734pt、旧模型长名称与12任务1080×795pt。[本轮评审](../design/reviews/2026-11-25-visual-weight/README.md)使用隔离额度／时间。
- debug／release构建在本任务前段通过，断点留下的发布包已完整生成。恢复后验证包与安装版签名、ZIP完整性及ZIP与App匹配；打包前后主程序和助手的Mach-O文件节一致，签名差异不视为代码变更。已安装 `/Applications/AgentFleetMonitor.app` 1.0.2 build23，19:44:21（上海时间）完成安装；build22备份 `.build/backups/AgentFleetMonitor-build22-20261125-194421.app`。安装版主程序与发布包逐字节一致，固定Gemini助手字节未变。
- 初次安装验收时Antigravity未运行，其他六来源已取得新数据。随后在后台启动现有Antigravity App，19:54:42重启Fleet进行最终采样；实际安装版19:54:42–19:54:45七来源全部取得新 `ok`。Antigravity于19:54:43返回两组四周期／四官方reset、11原始模型；Muse于19:54:45返回周额度与额外额度。确认Fleet单实例，安装记录 `.build/visual-weight-20261125-121315/install-marker.json`，脱敏验收副本见本轮评审。
- 此次仅改呈现，未重复build22的210项适配器离线检查、8项Muse发现检查或窗口完整检查；没有修改来源登录／OAuth／领取／源任务逻辑。减少透明度只在隔离副本验证，系统设置未改；实际桌面透景未截图，安装版屏幕外部点击等历史边界仍保留。

## 2026-11-25 大号仪表与双组并排（build24）

- 按「仍单调、图形小、单薄」的反馈，面板最大1320pt，Codex／Gemini仪表136pt／10pt弧线／36pt数字，Antigravity108pt／8pt／30pt；App图标36pt、名称17pt，单周48pt、积分44pt。Antigravity两组并排，标题与名单在上、周期仪表在下，Gemini正常额度青色、Claude／GPT蓝色；左5小时连续／右周7段及指定简称保留。
- 22原生布局、任务开合／近期切换、窗口生命周期、隔离减少透明度和56处对比度通过（主要数字最低3.46:1、小字4.81:1）。最后补足深色已领取与异常提示颜色。常规1320×617pt、异常660pt、12待跟进797pt、长名单与12任务825pt、旧长模型783pt；布局使用当前屏幕可见高度减48pt、最高1000pt预算，范围点击随实际宽度定位。本机2560×1440pt、可用高度1357pt；小屏实景未覆盖。[评审](../design/reviews/2026-11-25-richer-quota/README.md)为隔离数据。
- debug／release、签名、ZIP、安装版／发布包字节匹配通过，20:42:01（上海时间）安装1.0.2 build24；20:42:02–20:42:27实际App七来源新ok，Antigravity两组四周期／四官方reset与11原始模型保留。单实例，固定Gemini助手不变，build23备份 `.build/backups/AgentFleetMonitor-build23-20261125-204201.app`；记录 `.build/richer-quota-20261125-201339/install-marker.json`。仅呈现，未重跑适配器离线；系统偏好、领取、来源任务未改，桌面透景未截图。

## 2026-11-25 仪表下缘与reset基线（build25）

- 按用户实际截图，统一三张上排卡片的圆弧下缘、周期标签和底部reset基线。仪表区域靠下，Antigravity组内伸缩间距处理成员名字高度差；按圆弧实际末端补偿小仪表高度，reset统一11pt、28pt两行区域和8pt间距。大号仪表、颜色、名单与数据读取保留。
- 7个相关原生场景与任务开合／近期切换通过，包括浅深色、长名单＋12任务、左右名单长短不同、缺reset、异常与旧模型。常规1320×637pt，长名单＋12任务845pt。Apple Vision在浅／深／不等长名单图片中识别8／7／8条reset，可识别文本底边差异小于0.001px，人工检查确认对齐；深色缺一条OCR识别如实保留。[评审与坐标](../design/reviews/2026-11-25-quota-baseline-align/README.md)为隔离数据。
- debug／release、包／安装签名、主程序匹配和diff通过；21:03:15（上海时间）安装1.0.2 build25，固定助手字节未变，确认单实例。实际App21:03:16–21:03:19取得本次修改视图对应的Codex／Gemini／Antigravity新ok，Antigravity两组四窗口／四官方reset齐全。其余四来源在验收窗口内仍保留21:02成功缓存，安装后新成功尚未确认，不算新采样。build24备份 `.build/backups/AgentFleetMonitor-build24-20261125-210314.app`，记录 `.build/quota-baseline-align-20261125-205210/install-marker.json`。
- 后续复核已确认其他四来源也取得安装后的新ok；七来源均已刷新，初始验收窗口未确认的缺口已关闭，记录已回写安装marker。
- 本轮仅对齐，未重复build24的完整窗口或56项颜色采样，也未修改适配器、登录、领取或源任务逻辑。桌面透景未截图，历史验证边界保留。

## 2026-11-25 同行标签与统一毛玻璃（build26）

- WorkBuddy／Qoder“剩余积分”移到48pt数字后，与Muse／Grok Bot“本周”共用基线。自定义数值行布局预留未缩小字体的基线，长数字仅缩小数值，标签12pt固定。Antigravity隐藏GPT-OSS 120B，标题16pt／成员12pt同行显示“Gemini  Carbon • Neon • Hydrogen”和“Claude  Opus 5.5 • Sonnet 5.5”；原始模型与额度池保留。
- 实线、7段虚线及底层轨道通过同一regularMaterial圆弧遮罩叠加半透明来源色、高光和轻阴影；减少透明度时两种圆弧统一实色。保留已对齐的圆弧下缘／周期／reset。22原生布局与任务开合／近期切换、隔离减少透明度通过，浅深色／长积分／异常均已查看。普通1320×587pt、异常631pt、长名单与12任务841pt；[评审](../design/reviews/2026-11-25-inline-glass-quota/README.md)采用隔离数据。
- 22处局部文字对比度通过，主要数字最低3.62:1、小字4.65:1；四个下排标签字形底边在浅深色PNG中差异不超过1px。OCR识别小标签不完整，改用像素字形位置与人工检查，不将OCR失败记为通过。机械扫描、debug／release、签名、ZIP与字节匹配通过。本轮仅呈现，未重跑完整窗口／适配器；未实际领取、改写来源凭据或系统设置，桌面透景未截图。
- 23:16:48（上海时间）安装1.0.2 build26，助手字节不变、单实例，build25备份 .build/backups/AgentFleetMonitor-build25-20261125-231648.app；安装记录 .build/inline-glass-quota-20261125-224836/install-marker.json。首轮55秒仅确认Gemini新成功，Antigravity未运行；随后后台启动现有App并于23:30:04重启监控，Codex／Gemini／Antigravity在23:30:05–23:30:07新ok，Antigravity两组四周期／四官方reset齐全。Muse／Grok Bot／WorkBuddy／Qoder本次仍保留上次成功缓存，安装后新采样尚未确认。

## 2026-11-26 毛玻璃圆环边界（build27）

- 修复build26材料遮罩只覆盖圆弧中心线区域、外半边描边被截的问题。材料平面占用完整136／108pt仪表画布，路径内缩9pt后描边，移除外层9pt padding，路径直径与底部基线不变；圆弧阴影1pt／偏移1pt、读数面阴影3pt／偏移2pt，留在画布余量中。
- 8个相关原生布局与任务开合、隔离减少透明度通过，覆盖浅深色、满额度、周用尽、低额度、异常、长成员与旧模型回退。人工查看实线／虚线与小仪表外侧描边完整，正常1320×587pt、长成员与12任务841pt。[边界评审](../design/reviews/2026-11-26-meter-bounds/README.md)为隔离数据；未重复build26颜色或完整窗口／适配器检查，实景透景未截图。
- debug／release、包／安装签名、主程序匹配及diff通过，08:13:45（上海时间）安装1.0.2 build27；固定助手字节不变、确认单实例。build26备份 .build/backups/AgentFleetMonitor-build26-20261126-081345.app，记录 .build/meter-bounds-20261126-080316/install-marker.json。初次验收只有Codex／Gemini确认新ok；随后后台启动原先未运行的Antigravity，后续缓存复核七来源均取得安装后新ok，Antigravity08:21:26新成功，两组四周期齐全；该次来源仅提供Gemini两条官方reset，Claude两条reset未提供，不沿用旧缓存的四reset计数。未修改源登录、刷新、领取或任务逻辑。

## 2026-11-26 圆环颜色与背景分层（build28）

- 按「圆环颜色太暗、没有从背景中突出」的反馈，仅提高有效圆弧的色彩涂层不透明度至0.94–0.98、增强深色反射与窄边高光，浅色减少白色覆盖；轨道略提亮但仍从属于有效额度。实线、7段虚线与轨道仍共用regularMaterial，背景／读数文字色、136／108pt尺寸、内缩9pt路径和下缘基线保留。
- 8个相关原生布局与任务开合／近期切换、浅深色2个隔离减少透明度场景通过；普通1320×587pt、长成员＋12任务841pt。浅深色、低额度、长成员与深色减少透明度已人工查看，描边完整。16处弧线主体局部对比度均≥3:1，最低3.04:1，比build27代表性采样约翻倍；反射高光、抗锯齿、未使用轨道不当作主体采样。22处既有文字对比度通过；[本轮评审](../design/reviews/2026-11-26-meter-color/README.md)为隔离数据和局部采样，不宣称全界面或实际桌面透景覆盖。
- debug／release、发布包与安装版签名、ZIP完整性、两个程序逐字节匹配、源码指纹、机械扫描与diff检查通过。08:30:50（上海时间）安装1.0.2 build28，固定Gemini助手字节不变；build27备份 `.build/backups/AgentFleetMonitor-build27-20261126-083050.app`。安装记录 `.build/meter-color-20261126-082626/install-marker.json`。
- 初次安装只确认Codex／Gemini新成功；Antigravity未运行。后台启动现有Antigravity，确认唯一host／server后08:33:21仅重启Fleet，Codex／Gemini／Antigravity于08:33:21–08:33:23取得新ok，Fleet单实例。该次Antigravity两组四窗口、Gemini两条官方reset；Claude两条reset来源未提供，未补造时间。Muse／Grok Bot／WorkBuddy／Qoder本次仍保留08:26成功缓存，新采样未确认，不算安装后新成功。
- 本轮仅呈现，未修改适配器／登录／刷新／领取或源任务行为，未重复完整窗口与适配器检查；减少透明度仅在隔离副本验证，系统设置未改。实际桌面透景因无既有屏幕录制权限未截图，历史缺口继续保留。

## 2026-11-27 图标圆角与仪表细化（build29）

- 修复Codex卡片内图片仍为方形的问题：36pt图片在44pt底座之前统一裁8pt连续圆角，原始资源、菜单栏／任务图标不改。Codex／Gemini仪表128pt／6pt线宽／32pt半粗体，Antigravity100pt／5pt／26pt半粗体；反射线0.75pt，刻度、读数面和阴影减轻，保留鲜明配色与统一原生毛玻璃。下缘补偿改为读取真实半线宽，周期／reset对齐及完整内缩路径保留。
- 最后确认的8相关原生布局与任务开合／近期切换、浅深色2隔离减少透明度场景通过，普通1320×579pt、异常623pt、长成员＋12任务833pt。浅深色、长名单人工查看已完成；22文字局部对比度通过（大字最低3.62:1、小字4.90:1），16弧线主体采样最低3.10:1。深色细弧涂层略增强以保持可见性，不重新加粗线条。[细化评审](../design/reviews/2026-11-27-quota-refinement/README.md)与局部采样为隔离数据，不宣称实际桌面透景或全界面对比度覆盖。
- debug／release、包／安装版签名、ZIP与两个程序逐字节匹配、源码指纹、机械扫描和diff通过。21:30:02（上海时间）安装1.0.2 build29，只重启Fleet，固定Gemini助手字节不变，单实例；build28备份 `.build/backups/AgentFleetMonitor-build28-20261127-213002.app`。记录 `.build/quota-refinement-20261127-210729/install-marker.json`。
- 实际安装版七来源于21:30:03–21:30:11取得新ok，Antigravity两组四窗口／四官方reset齐全。仅展示修改，未改登录、来源适配器、刷新、领取或来源任务，未重复完整窗口与适配器检查；系统减少透明度设置未改，实际桌面透景未截图，既有验证边界保留。

## 2026-11-28 Impeccable 整体优化（build30）

- 统一品牌／来源／数值字重，单周与积分44pt半粗体、数值与单位继续共用基线；卡片16pt内边距／10pt内容间距、适配浅深色的图标底座、0.8pt玻璃边框。原生SF Symbols工具栏保留30pt操作区域，领取按钮30pt高／10pt圆角／12pt半粗体；任务区底色减弱。鲜明来源色、细圆环、左右周期、底部reset对齐、指定模型简称与筛选保留。
- 最终22原生场景、2减少透明度、6个1080pt隔离场景及任务开合／范围切换通过。1320pt正常591pt、异常639pt、长成员＋12任务845pt；1080pt正常584pt、长成员＋12任务861pt。浅深色、紧凑与长成员已人工查看。30文字局部对比度通过（大字3.83:1、小字4.99:1），16弧线主体最低3.29:1；[整体评审](../design/reviews/2026-11-28-impeccable-polish/README.md)为隔离数据及局部采样，不宣称全界面或实景透景覆盖。
- debug／release、机械扫描、源码指纹、包／安装版签名、ZIP与两个程序字节匹配、diff通过。21:37:03（上海时间）安装1.0.2 build30，固定Gemini助手字节未变、Fleet单实例；build29备份 `.build/backups/AgentFleetMonitor-build29-20261128-213703.app`，安装记录 `.build/impeccable-polish-20261128-192205/install-marker.json`。
- 后续实际App缓存核对七来源均安装后新ok；Antigravity两组四窗口，该次来源提供3条官方reset、1条未提供，不补造时间。仅样式修改，未改登录、适配器、刷新、领取或源任务，未重复完整窗口／适配器检查；1080pt和减少透明度只在隔离副本验证，系统设置未改，实际桌面透景未截图。历史缺口保留。

## 尚未完成的验证

2026-12-05 build33整体视觉精修：两排额度统一四列网格，跨列计入内间距；小环读数最高20pt并限制内圈宽度，移除装饰刻度；玻璃底层和边缘高光减轻；任务16pt两行、92pt行高保留，状态标签／字重／空摘录分层，领取按钮增加悬停反馈。35个场景初轮与14个场景最终确认、原生任务点击／清除独立检查通过；八个代表性文字样本对比度5.64–14.27:1，浅深色及1080pt长标题已查看。debug／release、签名、ZIP和安装字节匹配通过，固定Gemini助手字节未变。21:32:10（上海时间）安装并启动build33，旧build32备份 `.build/backups/AgentFleetMonitor-build32-20261205-213210.app`，记录 `.build/visual-polish-20261205-195222/install-marker.json`。本次未改来源读取、跳转或领取提交逻辑；预览为示例数据，机械检测不支持Swift，实际桌面透景未截图。见 [整体视觉评审](../design/reviews/2026-12-05-visual-polish/README.md)。

2026-12-04 build32按用户实景截图优化上下比例：额度数字44→36pt、主／组仪表108／84pt，任务标题16pt并预留两行、辅助文字12／13pt、每项92pt。24宽屏、6个1080pt、2减少透明度隔离场景与任务开合／范围切换通过；原生任务点击／清除独立检查通过。浅深色及窄屏长名单已查看，六个任务文字代表性对比度5.06–13.58:1；debug／release、签名、ZIP及安装字节匹配通过。20:38:57安装并启动build32，固定Gemini助手字节不变，旧build31备份 `.build/backups/AgentFleetMonitor-build31-20261204-203857.app`，记录 `.build/layout-balance-20261204-200706/install-marker.json`。仅调整呈现与检查工具，未改变来源读取、点击跳转或领取行为；检测器不支持Swift，未把空结果当作SwiftUI验收。预览为示例数据，实际桌面透景未截图，历史验证缺口继续保留。见 [比例评审](../design/reviews/2026-12-04-layout-balance/README.md)。

2026-12-04 任务跳转检查已覆盖桌面路由与非法 ID、CLI／桌面隔离、独立 PTY 上的原生进程和精确会话锁、缓存 TTY 变化、非 Codex 进程、cld session ID 变化／PID 复用／进程关闭，以及 iTerm／系统终端选择脚本编译。原生 SwiftUI 点击检查确认首页任务和历史行均调用对应任务跳转，右侧小叉只清除；22个既有布局场景及任务展开／收起／范围切换通过。真实 cay 已确认选中原 iTerm session（ttys002）。系统终端与 cld 无本轮真实窗口样本；Gemini 原生路由已在安装版二进制确认，具体会话落点与 WorkBuddy 落点仍需客户端实景核对。以上不代替安装版首次自动化授权验收。

build31 于2026-12-04 19:23:38（上海时间）安装并启动，debug／release、签名、ZIP完整性和包／安装版主程序字节匹配通过，固定Gemini钥匙串助手字节未变。实际App单实例，19:26:07的新任务缓存已确认包含cay、Gemini和Antigravity来源；旧版build30完整备份于 `.build/backups/AgentFleetMonitor-build30-20261204-192338.app`，验收记录 `.build/task-navigation-20261204-190949/install-marker.json`。本次只改点击入口和窗口定位，未修改额度适配器或任务读取器。

以下历史缺口不因本次任务与布局验收自动关闭：

- 2026-10-15 原生菜单栏与窗口检查通过，但桌面控制工具超时，实际安装版的屏幕外部点击收起尚未复测。
- Claude Code 已收到真实 hook 事件；等待审批全流程和异常退出仍未完整实测。
- WorkBuddy 任务实际点击跳转、安装版任务行及清除按钮的界面自动化验收尚未完成。
- 每日积分的新一轮实际发放尚未完整验收，既有已领状态不能替代。
- 开机启动使用 `SMAppService`，安装后的实际行为仍需验证。

来源及签名的已知缺口见 [稳定性规则](reliability-rules.md#7-已知缺口与验证边界)。历史结果见 [归档](archive/README.md)，不标为本次通过。

## 2026-12-18 Qoder CN 切换千问办公（build34）

- 本机已安装千问办公 `QwenWorkCN.app` 2.7.1／26121701。当前监控入口、卡片名称／官方图标／品牌色、设置连接、额度适配器与刷新均切换为千问办公；旧 Qoder 仅保留缓存解码兼容，不显示、不查询，也不迁移其余额和时间。
- `swift run fleet-check` 全部通过，千问办公新检查覆盖加密桌面会话、CN 来源约束、账号绑定、过期／未就绪登录、真实零和小数积分、缺失／布尔／负字段拒绝、401／403／404／500／429、Retry-After 冷却和原始成功数据保留。每日积分、菜单栏、浮层浅深色及窗口生命周期检查通过；窗口 fixture 补齐既有 FleetOrchestration 链接依赖。批量 UI 样本位于系统临时目录，不代表真实账号额度。
- 正式 `fleet-probe qwenWork` 于 14:27:07（上海时间）读取当前个人 CN 桌面账号成功，来源 `qwenwork-desktop-quota`，余额 899.9993 积分。服务器总额和已用为 null，未补造百分比或重置时间；响应账号与本机当前账号一致。
- release 打包与严格代码签名检查通过，14:40:19 安装 `/Applications/AgentFleetMonitor.app` 1.0.2 build34。实际 App 于 **14:40:26** 写入新的千问办公 `ok` 快照，晚于本轮安装／启动，余额 899.9993；只有一个固定路径监控进程，主程序与发布包一致。这份结果来自实际 App，不以旧缓存或独立探针代替。
- 新包保留安装前 Gemini 钥匙串助手的原字节并重新签名／打包；安装后助手和千问办公 `auth-v2.dat` 均确认字节不变。本轮静默读取，无新增授权窗口，没有登录、续期或回写客户端凭据。
- 千问办公只读签到状态路径在已核对的官方来源返回 404，因此领取明确为“暂不可领”，安装版每日状态也为 `unavailable`。未提交签到、通知领取或其他奖励写入；不将 Qoder 的每日 100 积分活动当作千问办公支持。
- 更新前备份 `.build/backups/AgentFleetMonitor-build33-20261218-143433.app`，最近保留 build31／32／33 三份回滚 App；更早 build30 已压缩至 `archives/AgentFleetMonitor-build30-20261204-192338.zip`，实际解压核对全部文件和严格签名后才移除散落副本。
- 当前仅个人 CN 浏览器会话完成真实验收；企业账号及其他协议尚未真实验证。临时签名、客户端内部存储／接口的维护边界继续存在。本轮没有变更其他来源登录逻辑；历史 UI 桌面交互等边界不据此宣称全部解决。
