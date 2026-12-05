# LocalAgent 0.2.2 模型目录与选择器

## 使用方式

设置 → AI服务商 → 编辑/添加 → 地址和API Key → 获取服务商模型 → 核对目录地址与密钥接收方 → 确认获取 → 选择模型 → 搜索/点选 → 核对并保存。

模型目录仅在你点击并确认后读取。读取失败不清空手填模型；服务商没有/models或拒绝目录权限时仍可手填。目录只返回API模型ID，不证明该模型当前可调用、当前密钥有权限或兼容ChatCompletions。

以用户截图中已带/v1的基础路径为例：目录为该路径下/models，聊天仍为/chat/completions；不会再加一层/v1。没有向截图的服务地址发测试请求或获取用户密钥。

## 安全与兼容

- ProviderEndpoint.modelsURL从已验证的ChatCompletions地址同源派生，不接受返回next/url做后续请求。
- 显式确认冻结URL、base/v1、provider/Keychain账号、草稿Key摘要和120秒期限；地址/key/v1/失活/离页使确认和结果失效。没有把原始Key存入确认状态。
- 仅GET，无聊天/项目文件/提示词/推理请求，无Cookie/cache/credentialStorage，不重定向、不降低TLS。
- 接收前检查Content-Length，接收时严格1MiB剩余容量；最多2048原始条目，ID256UTF8字节，去重保服务排序，坏UTF8/控制字符失败，无预置生产模型。
- 25秒绝对截止、取消与完成由锁保证一次resume，旧controller generation不能覆盖新状态。
- 新Key仅内存用于此次请求，获取不保存；旧Key仅按编辑providerID读取，不从其他服务商fallback。
- 选择仅更新draft.model，不联网不自动保存。原文件审批、Shell/Codex未接入状态不变。

## 验证口径

真实Xcode16.4/iOS16目标编译通过；Mac URLProtocol离线测试57条通过，含URL/解析/大小/缺Key零请求/无body/无分页/HTTP错误/取消/确认失配过期。该重定向夹具只返回302状态，不覆盖真实URLProtocol重定向回调；回调拒绝有源码证据但仍需平台链路测试。

DEBUG-only UI夹具需固定.invalid域、测试Key和专用启动参数，Release二进制不带该模拟类；其列表不冒充服务商实际可用模型。模拟器测试截图若出现uitest-model-*即离线测试数据。

首轮已获取离线目录但键盘影响列表选择；后续FocusState版本在自动化输入地址时失败，未交付为成功。最终改为系统resignFirstResponder收键盘并修正测试输入顺序，0.2.2(8)/e631cc80a3805dd65d90fb3fa465bda83f7a709e/run47462750374全部任务成功。iPhone16模拟器三条测试218.683s/0failure，其中目录确认取消/再获取/搜索beta/选择/回填/取消编辑111.312s，通过实际截图检查。不是iOS16设备、真实服务商认证或模型推理验收。
