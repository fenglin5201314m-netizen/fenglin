# 模型发现安全独立审查

## 结论

最终源码静态审查未发现需阻断的严重安全问题；初审缺失的请求入口、确认快照和选择器已补齐。本结论不是 iOS 构建、真机 Keychain、后台竞态或 UI 生命周期验证通过的声明。

审查范围：ProviderEndpoint.modelsURL、ModelCatalog、ModelDiscoveryClient、ModelDiscoveryController、ModelFetchConsent、AgentStore.discoverModels、ProviderSettingsViews、ModelPickerScreen，以及离线测试源码。除本报告未修改代码；未读取真实密钥/环境变量，未请求真实服务商。

## 已闭合的关键边界

- 地址仅从既有 HTTPS 严格校验后的 Chat Completions URL 确定性派生；保留同源、端口与路径前缀，不使用响应中的 endpoint、next 或分页链接。
- 点击获取先创建 ModelFetchConsent，冻结 URL、baseURL、appendV1、providerID、keyAccount、输入密钥摘要，120 秒过期；确认时重新比对。确认显示冻结后的准确 URL；旧密钥配改变后的服务地址有明确警告。本次确认不由保存确认代替。
- AgentStore.discoverModels 校验活动状态、忙碌/审批状态、配置可写、任务取消和 expectedURL。优先用本次输入，否则只按指定 providerID 查询其 keyAccount 后读取 Keychain，没有其它服务商密钥兜底；读后再检查取消。此入口无配置写入或推理。
- 传输固定 GET、无正文；独立 ephemeral session，关闭 cookie、缓存及 credential storage，拒绝重定向，不降低 TLS 验证。错误仅显示受控文案/HTTP 状态，无响应正文、密钥或请求日志。
- Content-Length 前置检查，加上接收过程中的剩余容量检查，使应用缓冲不超过 1 MiB；25 秒绝对截止。终止状态和锁保护 continuation 单次完成；取消早于启动亦有处理，完成清理 task/session。
- 解析仅取实际 data[].id：最多 2048 原始条目、单 ID 最多 256 UTF-8 字节，严格检查 UTF-8/类型，拒绝控制字符及双向文本控制字符；去重并保留服务端顺序，无静态模型、推断或失败回退。
- 地址、appendV1、密钥变化及后台、离页、取消均失效确认/目录并取消任务；controller 的 generation 和取消检查抑制旧回调。失败不覆盖 draft.model。
- 选择器只展示返回 ID，调用侧再次核验 active、sourceURL、成员资格及忙碌/审批状态；选择只改 draft.model，不保存、不联网。界面明确提示列表不代表调用权限、当前可用或 Chat Completions 支持。
- DEBUG UI fixture 需专用启动参数、固定 .invalid URL 和测试密钥，并由 #if DEBUG 隔离；不把 fixture 当作真实服务商模型证据。

## 测试证据与剩余验证

- 本地复跑 Tests/test_ios16_contract.py：62 项 PASS，仅源码合同，不代表 Apple SDK 编译或 UIKit 运行。
- 已阅读 Tests/test_model_discovery.swift；覆盖 URL 派生、解析限额、确认快照失配/过期、单 GET 无正文/无分页、错误状态/大小/取消等。父代理报告 Mac URLProtocol 测试在 job 47455953621 PASS；本审查未独立读取该 job 日志，不把转述当作独立执行证据。
- 该测试的 redirect 模式模拟 302 响应，不实际触发 URLProtocol 重定向回调；拒绝跳转有源码证据，但完整 Foundation 重定向链行为仍需平台验证。
- iOS 构建、controller/UI 生命周期测试、后台/取消竞态、真机 Keychain 行为尚未独立验证；发布证据应准确标注这些边界，不应称为已完成真机安全认证。
