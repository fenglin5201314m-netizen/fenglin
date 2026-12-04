# 官方 Codex 功能映射 — LocalAgent 0.2.0

用户已明确选择 OpenAI 官方 `openai/codex`，不是安卓项目。应用仍是独立 LocalAgent；原生界面不代表 OpenAI 官方产品，也不是 Codex 官方现成 iPhone UI。

协议来源：官方 Codex 0.174.0 `app-server generate-json-schema` 导出结果。上游 https://github.com/openai/codex ，Apache-2.0。

| 官方机制 | 当前完成范围 | 尚未完成 |
| --- | --- | --- |
| app-server stdio 初始化 | initialize / initialized 编解码、事件分类、256KiB行/8MiB输入边界 | IPA内真实 transport、引擎进程启动与握手 |
| thread/start/list/resume | 结构化请求构造和协议测试 | 从官方引擎读取/恢复真实 thread |
| turn/start/interrupt | 官方字段、安全只读默认、停止请求构造 | 在IPA内向真实引擎发回合 |
| 命令/文件审批 | 已知请求仅返回单次 decline；未知请求返回方法错误 | 可信审批UI与冻结原件版本/变更集合绑定；没有暴露accept/允许全部 |
| 会话列表 | 本机API聊天的持久化/多会话/停止回复 | 这些会话不是Codex thread，不伪造official thread ID |
| Shell、文件补丁、Git测试 | 仍无可用IPA执行器 | 64位Linux底座隔离/生命周期/默认沙箱兼容及签名真机验收 |
| 登录、MCP、插件、skills | 无 | 原版引擎接入后再逐项验证，不伪造登录状态 |
| 原生iOS界面 | iOS16基础组件的会话首页、侧栏、项目、设置、代码围栏文本 | 真实iOS16/iPad键盘旋转/文件提供者触摸验收 |

默认安全策略：协议构造只提供 read-only；approvalPolicy 支持 untrusted/on-request，不提供 never。所有审批回调当前只拒绝。它是协议基础，不是运行时沙箱替代品，更不是完整 Codex 已移植。

现有模型对话仍调用用户配置的 HTTPS Chat Completions 服务，页内明确标注“API 对话 · Codex 引擎待接入”。没有虚构命令卡片或工具执行结果。

iOS16适配以Xcode将deployment target设为16进行编译、包内MinimumOSVersion/LC_BUILD_VERSION核验为门槛；仅改plist不算适配。设备系统版本兼容仍需实际iOS16运行。
