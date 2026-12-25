# 千问办公当前接入

更新于 2026-12-18；替换原 Qoder CN 的活动监控入口。

## 当前实现

- 使用本机 `/Applications/QwenWorkCN.app`（已核对版本 2.7.1，build 26121701）官方图标，卡片和设置均显示“千问办公”，后台每 5 分钟查询积分。
- 唯一默认登录来源是 `~/Library/Application Support/QwenWorkCN/auth-v2.dat` 与 `QwenWorkCN Safe Storage` 钥匙串。只在内存解密当前 CN 浏览器会话，不读取旧 `auth.dat`、Qoder CN 登录或其他来源，不登录、续期、兑换令牌或回写客户端凭据。
- 核对 schema 3、当前 active 会话、有效期、CN 官方来源和当前账号。仅请求 `GET https://gateway.qwenwork.cn/api/v1/adapter/user/account-context?include=user,plan,quota`；禁止重定向，不保存 Cookie、token 或密码。
- 要求响应成功标识为 `ok`，账号 ID／个人或企业标识与桌面会话一致。显示服务器明确给出的 `quota.remaining`；总额与已用为 null 时不填百分比或重置时间，不重复合计旧套餐和加购积分。
- 401、403、429、网络和格式变化分别处理；429 遵守 Retry-After。失败保留千问办公上次成功余额及原始时间。
- `qoder` 枚举仅用于解码旧缓存，已退出当前监控。旧缓存原样保留，不改写成 `qwenWork`，避免将 Qoder 余额和时间当成千问办公的数据。

## 每日积分边界

当前 CN 客户端静态代码中的只读签到路径 `/sash/api/v1/me/daily-check-in/status` 在已核对的官方来源返回 HTTP 404。千问办公卡片的领取状态明确为“暂不可领”，不会轮询或提交领取，也不调用客户端的每日积分通知领取接口。Qoder 的活动、奖励与接口已经移除；旧“每天 10 点领取 100 积分”的规则不适用于千问办公。

## 授权与验证

自动读取禁止弹窗；需要授权时提示用户在设置中主动“连接千问办公”。首次连接和临时签名升级可能需要钥匙串授权，不能承诺永久免授权。本机探针已静默读取当前会话，未触发授权窗口。

离线检查：`swift run fleet-check`、`python3 packaging/check_daily_credits.py`、`python3 packaging/check_menu_bar.py`，界面变更同时运行 `packaging/check_popover_layout.py` 与 `packaging/check_windows.py`。真实查询只执行 `swift run fleet-probe qwenWork`。发布后以实际安装 App 的新成功快照验收，见 [验证记录](validation.md)。

已安装 1.0.2 build34，实际 App 在 2026-12-18 14:40:26（上海时间）取得新的 `ok` 快照，余额 899.9993 积分；源登录文件和既有 Gemini 钥匙串助手字节不变，无新增授权窗口。

当前已核对个人 CN 浏览器登录；企业账号、其他协议或部署尚未真实验收，无法确认时显示适配异常。接口与客户端存储属于内部实现，仍有后续版本维护边界。
