# 核心安全复核处理状态

范围：静态源码审查；没有 Swift/Xcode/iOS 编译或设备验证。审查代理 DA7A295F 未修改生产代码。

## 本快照已修正

- 批准入口改为 `approvePending(requestID:workspaceID:)`，UI 传递展示的不可变请求/工作区身份；Store 首先核对，再消费，不能从旧页面批准新的 pending。
- MutationApproval 冻结 workspaceID，pending 为 `private(set)`；批准要求 UIApplication active；willResignActive 使审批失效。
- 模型流回调声明 @MainActor @Sendable；移除额外 MainActor.run。
- SSE 改用逐字节有界解析，单行256KiB、总网络输入4MiB、处理期限90s，超限失败；仍需实际网络/取消测试。
- 删除不可靠的 rename/备份/回滚试验实现。原件提交方法无条件拒绝；没有可通过切常量启用的后门。
- Shell 与原件提交资格常量保持 false，没有实际 guest 执行实现。

## 仍为下一阶段阻断

- 原件事务：并发版本冲突、目录身份/TOCTOU、metadata保持、持久日志、崩溃恢复、已发布后清理失败和结果未知处理。
- 文件提供程序模型及 security scope 真机行为，根/父目录并发移动的读取边界。
- 独立 I/O worker，避免 MainActor 同步协调/枚举阻塞。
- 真实 Apple SDK 下 SwiftUI/NSFileCoordinator/Actor/C桥接编译。
- 已废止但仍显示的审批页安全处理需 UIKit 设备回归。
- 模型错误内容/异常日志不得泄漏凭据，Keychain/SSE流需真机验收。
- 本机运行时的 mount、realfs、offload、fd/mmap/hardlink 隔离；当前完全未接入，不能称已完成这些隔离测试。

C 状态机仅证明一次性凭据的逻辑，不证明人类点击身份；可信 UI 和工具路由隔离仍是必要条件。NSFileCoordinator 不是任意 POSIX 写入者的安全锁。

## 0.1.1 继续开发

- 文件读取/书签恢复/只读协调移入 FileReadWorker actor，无写入探针，返回普通 Sendable 值。枚举扫描最多5000/返回1000，取消和旧 generation 结果拒绝。仍需 Apple SDK 编译和 File Provider 实测。
- 增加人工另存副本流程：审阅冻结 before/after 和 SHA256，再点按钮显示系统 FileExporter，用户选择目标/保存/必要时覆盖。此操作不自动写原路径，系统选择覆盖可变更目标；没有称其为已验收的原件事务。
- 导出不注册模型工具，不提供模型审批入口，Shell与自动原件提交仍禁用。
