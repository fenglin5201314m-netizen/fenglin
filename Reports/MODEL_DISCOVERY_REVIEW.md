# 模型发现安全独立审查

审查范围：显式 GET /models 的地址、密钥、确认、取消/失效、响应解析与选模边界。禁止真实服务商请求、环境变量/真实密钥读取；除本报告不修改源码。

## 初始状态

初次检查时尚无 `Core/ModelCatalog.swift`、`Core/ModelDiscoveryClient.swift`，编辑器仍是 0.2.1 的手填模型界面，故暂不对新功能给出通过结论。

## 必须满足的设计闸门

1. 从 `ProviderEndpoint.resolve` 已验证的完整 Chat Completions URL 确定性替换最后 `chat/completions` 为 `models`，保持同一 scheme/host/port/前缀；不可相信服务端 endpoint、Location、next 或分页链接。
2. 只有“获取”→明确确认后可发一次 GET。确认显示最终绝对 URL、发送密钥的来源，以及无用户内容/不作推理。旧 Keychain 密钥配新地址必须显著警告且此次明确同意；保存确认不能替代获取确认。
3. 请求绑定不可变 URL、密钥来源和 generation。输入地址、appendV1 或密钥变化，后台、离页、取消均取消底层任务并失效确认、结果与旧回调；确认与请求间再次核对。Keychain 仅此请求按 `provider.keyAccount` 读取，绝不从其它服务商兜底。
4. 独立 ephemeral URLSession，禁缓存/cookie/持久认证存储、拒绝全部重定向，不放宽 TLS；GET 无正文，Authorization 不进入 URL/日志/错误/配置。
5. 必须在接收过程中实施 1 MiB 上限，不能只在 `data(for:)` 全量下载后检查。处理 cancellation-before-continuation、取消/完成竞态、单次 resume、session 清理及总超时；错误正文不显示。
6. 只接收实际响应 `data[].id`；最多 2048 条，单 ID 最多 256 UTF-8 字节。严格类型/编码校验，无默认/推断模型，禁止隐藏控制字符。失败不覆盖已有所选模型。
7. 选列表项只改 `draft.model`，不保存 Keychain/配置，不测试或推理；明确列表不证明 Chat Completions 兼容性、权限、可调用性。

## 验证限制

当前 iSH 环境未发现 Swift/SwiftC/Xcode；可做源码/合同核查，不能宣称 iOS 编译、URLSession delegate 行为、URLProtocol 测试、后台竞态或真机 Keychain 已验证。不得将 mock 响应误称服务商的真实可用模型。
