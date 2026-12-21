# Blog 遥测契约 v1

基于 SDK 0.1.3 的本地候选，Schema 1，Policy 1。沿用六方法、Consent 和既有 Tracker；无新增跨会话身份。完整字段与约束以 `schema/event-registry.json` 为准，五事件对应 `rules` 为单一事实来源，三语言校验相同。

- `page_summary`：page_id 在每次实际页面进入时随机 UUIDv4；snapshot_seq 从 1 递增；visible_ms / active_ms 为累计毫秒，最大 24 小时，active 不超过 visible；depth_pct 为正文最大阅读百分比；scrolled 区分未滚动；game_available 为实际小游戏曝光。后台低频快照不得充当互动。
- `blog_diagnostic` 仅带 page_id、action_id、synthetic、条件必填的 run_id、kind（rage_click/dead_click/feature_error）和 feature（navigation/reading/search/copy/feedback）。用于低频统计，禁止提交错误消息、DOM、坐标或正文。重试复用 action_id。
- `blog_interaction`：每个实际动作一个随机 action_id，重试沿用同一 ID；action 只使用注册枚举；target_key 是受控内容标识，搜索只记录结果数和点击位置，不发查询。
- `game_round_summary`：首次实际清理节点才开始一局；默认启用不等于参与。round_id 每局新 UUID；snapshot_seq 累积递增。cleared > 0，0 < total <= full_total，completed 严格等于 cleared == total。scope full/recent/filtered 区分全图和当前视图。比例由查询计算。start_kind default/selected 只表示初始选择方式。
- `game_config_summary`：每次配置变化结束旧段，config_seq 从 1 递增；段内 snapshot_seq 递增，cleared 和 duration_ms 为该段累计，不与整局相加。sound_scheme 和 muted 描述该段配置。保留已结束段供查询分组。

所有 UUID 小写 v4；page_key / previous_key / target_key 最大 120 字符、允许字母数字下划线连字符冒号，例如 zh:notes:introduction、en:profile、zh:home；不传路径、正文、自由文本。entry_domain 仅域名或 unknown。entry_channel 仅 unknown/referral/internal/organic/social/email/paid/other/ai/video/community，UTM 原值必须由宿主映射到这些分类；缺失 referrer 记 unknown，不推断直接访问。

synthetic 必填。测试时为 true 并带 run_id UUID；自然事件为 false 且不带 run_id。此标记为客户端声明，不作为身份认证。

隐藏仅保存累计快照；恢复同局继续累加，不新开局；restore、switch 和离开前结算，重玩新 round_id。查询按 page_id / round_id（配置另加 config_seq）选最大 snapshot_seq，不能直接求所有快照之和；相同序号重复投递不增加统计。首次全清只计一次。切换模式结束旧局。SDK 校验单次状态，不维护或保证服务端幂等；宿主负责生命周期，查询负责去重。

Web 使用 `eventPage: () => ({path: canonicalPath, title: ''})` 在 track() 同步入队时捕获归属，导航后不将旧事件移到新页；未配置保持旧行为。`page({path, page_id, synthetic, run_id?})` 支持 PV 短期标记，三项元数据必须整体合法。关闭自动 PV，再由宿主对软导航去重。事件 URL 使用规范化 page 路径，业务属性使用内容 key。

本 SDK 不自动监听 DOM、计时、读滚动或逐帧上报。所有计数在宿主本地累积并低频发送，分析故障不影响主交互。


```ts
const analytics = createWebAnalytics({
  ...deploymentConfig, autoTrack: false, allowUtm: false,
  eventPage: () => ({ path: currentCanonicalPath, title: '', referrer: previousCanonicalUrl }),
});
const pageId = crypto.randomUUID();
analytics.page({ path: currentCanonicalPath, referrer: previousCanonicalUrl, page_id: pageId, synthetic: false });
analytics.track('blog_interaction', {
  page_id: pageId, action_id: crypto.randomUUID(), action: 'atlas_read',
  target_key: 'zh:notes:introduction', synthetic: false,
});
// 合成验收每个事件/PV均传 synthetic: true, run_id: 同一随机UUID。
// 导航前结算旧page，更新currentCanonicalPath后创建新pageId并发一次PV。
// 游戏导读/列表动作可带round_id关联所属游戏局。
```

referrer 在 page() 与 eventPage() 入队时规范化：外域只保留 origin，本站保留 origin+pathname，均删除 query/hash。缺失明确为空，不沿用 document.referrer；首落地由宿主一次读取并清洗，后续导航传上一规范页面。beforeSend 再统一清洗，避免直接 Tracker 调用留下原始查询。

既有事件也可显式附加 synthetic/run_id；未附加保持兼容。只要附加任一项即验证整组，true 必须 v4 run_id，false 禁止 run_id；不自动写入，仍受 40 个实际属性上限约束。


## 手动页面与性能

- 使用 `autoTrack:false, performance:true`，每次真正换页发送一次带新 page_id 的手动 PV。加载候选 Tracker 后，首个允许的 PV 才启动观测，无自动点击和自动 PV。下一页、隐藏、离页或 10 秒超时会结算，每页最多一次。首次加载指标只属于文档首屏，后续页面仅采集可观测的交互与布局指标。页面标记 synthetic 或带 run_id 时跳过性能，性能接口没有合成标记。旧 Tracker 仍可接收 PV 和事件，手工模式下缺少性能数据。应先升级后台与 Tracker。
- 带 page_id 的 Web 上报使用捕获时的秒级 timestamp 和 0 到 999 的 timestampOffsetMs。旧服务会忽略毫秒部分。新服务保留实时访问超时切分，原有只传秒的历史导入规则不变。
- 仅在宿主已严格筛选首落地渠道、来源和推广位枚举后启用 allowUtm，后续传无查询的规范路径。SDK 的参数名过滤不能替代宿主对值的限制。外域仅保留 origin。正文在 page_summary 明确传 is_article 布尔值，尤其是非 ASCII 路径。首页精选使用 featured，预览、搜索结果、作者入口和导读应带真实 target_key，导读另带所属 round_id。
