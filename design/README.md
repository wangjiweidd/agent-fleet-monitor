# 设计资料

## 当前入口

- [2026-11-26 圆环边界修复](reviews/2026-11-26-meter-bounds/README.md)：build27修复毛玻璃遮罩裁掉外侧描边，限制阴影外溢，保持大小与基线；8相关布局通过。

- [2026-11-25 同行标签与统一毛玻璃圆环](reviews/2026-11-25-inline-glass-quota/README.md)：build26积分标签跟随数字并对齐“本周”，两组标题／简称同行、隐藏GPT-OSS 120B，实线与虚线统一原生毛玻璃；22布局与22对比度通过。

- [2026-11-25 仪表下缘与reset对齐](reviews/2026-11-25-quota-baseline-align/README.md)：build25统一圆弧下缘、周期与reset基线，兼容模型名长短差异；7相关布局与原生文本位置检查通过。

- [2026-11-25 大号仪表与双组并排](reviews/2026-11-25-richer-quota/README.md)：build24将仪表放大至108／136pt、图标36pt，Antigravity两组并排，增强玻璃与刻度细节；22布局、窗口和56处对比度通过。

- [2026-11-25 视觉层次加强](reviews/2026-11-25-visual-weight/README.md)：build23加强卡片材质、圆环与数字层级，保留左5小时连续／右周分段；22个布局场景、减少透明度和38处文字对比度通过。

- [2026-11-24 Antigravity 小圆环](reviews/2026-11-24-antigravity-dials/README.md)：build20每组两个68pt周／5小时圆环，组名与模型名单在左侧；22场景通过。

- [2026-11-24 Antigravity 模型名筛选](reviews/2026-11-24-antigravity-members-filter/README.md)：build19隐藏用户指定的两个模型名字，保留组周期和原始数据；22场景通过。

- [2026-11-24 Antigravity 组内模型名](reviews/2026-11-24-antigravity-members/README.md)：build18在组标题下露出服务声明成员，保留周期读数去重；22场景通过。

- [2026-11-24 Antigravity 重复信息精简](reviews/2026-11-24-antigravity-distill/README.md)：build17保留两组周／5小时读数，移除首页逐模型重复表达，旧缓存仍有模型回退；19场景通过。

- [2026-11-24 Antigravity 周额度](reviews/2026-11-24-antigravity-weekly/README.md)：build16新增服务声明模型组的周／5小时额度，模型明细保留；18场景及菜单栏周用尽检查通过。

- [2026-11-24 重置时间去重与更鲜明毛玻璃](reviews/2026-11-24-reset-glass/README.md)：build15，相同reset共享组标题、模型额度独立；15场景及窗口／对比度通过。

- [2026-11-24 鲜亮配色](reviews/2026-11-24-vivid-color/README.md)：build14配色记录，14个浅深色与边界场景、对比度和任务开合检查通过。

- [2026-11-24 双周期仪表与任务开合](reviews/2026-11-23-model-dials/README.md)：build13布局记录，原生毛玻璃、Antigravity首页7个基础模型、单周额度无进度条。

- [2026-11-23 完整额度与常驻领取](reviews/2026-11-23-visible-quotas/README.md)：按用户纠正，恢复多周期、全部模型额度及卡片内领取按钮，任务默认折叠。

- [2026-11-23 App 独立分组](reviews/2026-11-23-app-boundaries/README.md)：用户否定平铺后修正为独立卡片，额度优先与折叠任务保留。

- [2026-11-23 额度优先界面](reviews/2026-11-23-antigravity/README.md)：七来源总览、Antigravity 明细与默认折叠任务。
- [界面规范](ui-guidelines.md)：以当前源码核对的布局、配色、窗口和交互。
- [品牌说明](brand/README.md)：当前 C 状态雷达与正式资产。
- [2026-10-11 UI／Qoder 复查](../docs/archive/ui-review-2026-10-11.md)：对应 `reviews/2026-10-11/`，为当时的验收记录。

build9–17 的截图保留为历史；隐藏核心额度、领取操作和推测模型系列分栏均已被后续反馈修正。按最新反馈，Antigravity以服务声明的双周期汇总为主，组内露出模型名字，移除重复模型额度表；以当前界面规范为准。

## 历史方案

`previews/` 为静态探索与当时的原生截图，不参与 App 编译、打包或运行，不需要常驻网页服务。目录保留，便于追溯设计选择：

| 目录 | 历史用途 |
| --- | --- |
| `visual-directions/` | 初期视觉方向对比 |
| `expandable-directions/` | 可扩展布局方案，包含早期 E 方案记录 |
| `double-ring/` | 双环与紧凑卡片探索 |
| `refined-quota/` | 额度卡片、横向仪表和视觉迭代 |
| `two-row-grid/` | 早期五卡两排布局 |
| `apple-native/` | 苹果原生材质探索 |
| `header-controls/` | 顶部刷新与更多操作探索 |
| `radar-glass/` | 2026-10-05 玻璃风格状态截图 |

这些预览可能使用演示数据、旧尺寸或旧 Agent 数量，不能作为当前额度或界面现状。

- [旧 UI 规范及演变](history/ui-evolution-through-2026-10-04.md)
- [2026-10-05 玻璃方向记录](history/glass-ui-2026-10-05.md)
- [品牌版本历史](brand/history.md)
