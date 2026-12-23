# TypeScript SDK

本文中的 `analytics.example.com` / `analytics-cn.example.com` 是通用示例，不是可用服务；实际 Endpoint、区域与 Website ID 必须由宿主产品配置提供。

同一包提供 Browser 与 Node 两个入口，运行时依赖为零。发布前从同一提交构建并安装本地 `.tgz`。确认 npm 已提供该版本后，使用以下命令锁定依赖。

```bash
npm install --save-exact @seetheforest/formami-sdk@0.1.4
```

包是 ESM、目标 ES2022，要求 Node.js `18.18+`。必须从 `/web` 或 `/node` 子路径导入，不提供根入口。Endpoint 与 Website ID 由产品环境配置注入；Website ID 不是 Secret，任何 HMAC Key、npm Token 或业务凭据都不能进入客户端配置。

## Browser

手动 PV 请设置 `autoTrack: false`，每次实际进入页面生成新的 `page_id`，并明确传入 `synthetic`。带 `page_id` 的 Web PV 和自定义事件使用同一份 `productVersion` 配置填充 `data.product_version`。毫秒时间、来源分类和诊断事件见 [Blog 遥测契约](https://github.com/SeeTForest/formami-sdk/blob/main/docs/blog-telemetry.md)。

SDK 只会在 Consent 为 `granted` 后加载 Formami Tracker。普通调用同步返回；Tracker 在下一微任务异步执行。

```ts
import { createWebAnalytics } from '@seetheforest/formami-sdk/web';

const analytics = createWebAnalytics({
  endpoint: 'https://analytics.example.com',
  websiteId: '<WEBSITE_ID>',
  hostname: 'product.example.com',
  product: 'my-product',
  environment: 'production',
  surface: 'web',
  productVersion: '1.0.0',
  initialConsent: 'unknown',
  domains: ['product.example.com'],
});

analytics.setConsent('granted');
analytics.track('download_clicked', {
  artifact_type: 'windows_x64',
  channel: 'website',
});

// 撤回时立即停发并清空身份与待发事件。
analytics.setConsent('withdrawn');
```

Browser 默认 `autoTrack: true`、`allowUtm: false`、`performance: false`、`queueCapacity: 100`、`timeoutMs: 3000`。只有 Consent 为 `granted` 时才加载 Tracker。业务热路径不等待 `flush()`。

登录后调用 `identify()`，退出后应撤回账户身份并按产品规则建立新的匿名/安装身份。不要把 Email 或裸数据库主键作为 ID。

## Node / OpenCode / 后端

```ts
import { createNodeAnalytics } from '@seetheforest/formami-sdk/node';

const analytics = createNodeAnalytics({
  endpoint: 'https://analytics.example.com',
  websiteId: '<WEBSITE_ID>',
  hostname: 'worker.example.com',
  product: 'my-product',
  environment: 'production',
  surface: 'node',
  productVersion: '1.0.0',
  userAgent: 'MyProduct/1.0.0 FormamiSdk/0.1.4',
  initialConsent: 'granted',
});

analytics.track('operation_completed', {
  feature: 'agent_run',
  duration_bucket: '10_30s',
});

// 仅在受控关闭阶段尽力刷新，不要在请求/命令热路径 await。
await analytics.close();
```

插件不得采集 Prompt、回复、代码、路径、终端命令或 Tool 参数。付款、退款、订阅和许可证事实只由可信后端发送。

Node 默认队列容量 `1000`、批量 `25`、刷新间隔 `5s`、超时 `3s`、重试 `3` 次、事件寿命 `24h`。所有队列都有硬上限；断网、429、5xx、超时和重试耗尽只影响 Analytics。

配置、Identity、Consent、事件和诊断码的完整说明见 [SDK 配置与运行指南](https://github.com/SeeTForest/formami-sdk/blob/main/docs/configuration.md)。

## 构建

```powershell
npm ci
npm test
npm pack --dry-run
```
