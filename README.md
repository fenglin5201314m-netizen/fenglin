# LocalAgent — 0.1.1 源码原型

**这是开发中的 iOS 源码工程，不是已经构建、签名或验收的 IPA，也不是完整 Minis/Codex。**

用户目标：普通签名、手机本机工具执行，授权目录可读取，但修改/覆盖/删除/移动/重命名原文件必须逐次明确批准。当前快照优先建立权限边界；尚未完成的执行和原件提交能力默认拒绝，不以关闭安全功能来换取可运行。

## 当前写出的模块

- SwiftUI 聊天、文件、活动、设置四页。
- HTTPS OpenAI-compatible `/chat/completions` SSE 文本流；不跟随重定向。密钥仅存 Keychain，界面不回读旧值。
- 聊天历史与文件夹书签保存在 App 私有 Application Support。
- 系统文件夹选择器、security-scoped bookmark、读取授权文件；UTF-8 文本上限 2 MiB，列表上限 1000 项。
- 内存中编辑提案、修改前后预览、独立确认页、默认拒绝。
- 新增只读 FileReadWorker actor，文件夹协调、枚举和文件读取不再占用主 actor；旧结果以 generation 和前台状态拒绝。
- 新增“审阅并另存副本”：冻结内容后由 SwiftUI FileExporter 显示 iOS 文件面板，用户自行选择目标并保存。默认新文件名带 edited- 前缀；若用户明确选择覆盖，系统可能替换所选目标。
- C 生产核心：路径 UTF-8/组件校验、确认过期、拒绝、一次性消费、请求/工作区/内容绑定、禁止重放。
- `workflow_dispatch` 手动 GitHub macOS 构建流程，无证书、不登录 Apple ID。

## 本快照明确不具备

1. **本机 Shell/Python/Node/Git/Codex 引擎未接入**。`UnavailableRuntime` 始终拒绝，不回退到宿主 Shell，也不虚构输出。
2. **自动原文件修改/删除尚未实现可发布事务**。`SafeFileIO.commit` 总是抛错；即使确认也不写入。未合格的 rename/回滚试验实现已移除，不能仅翻转常量启用。手动 FileExporter 是另存操作，不冒充自动事务；它不会自动选择原文件，也不取得原件写入路径。
3. 尚无模型自动调用工具的执行循环；当前模型请求不注册工具，收到 tool_calls 拒绝。
4. 尚未执行 Swift/Apple SDK 编译、iOS 文件提供者测试、Keychain/SSE 真机验收或 IPA 安装。
5. 未实现用户文件移动/重命名/目录删除、批量提交、恢复日志、文件权限/ACL/扩展属性保持、File Provider 并发冲突恢复。
6. 文件读取已迁入独立 actor；系统提供者阻塞、取消、背景切换等行为尚未真机验收。App 私有历史/授权 JSON 的小量持久化仍在主 actor。
7. 本机模型推理不包含在内；模型请求发送到用户配置的 HTTPS 服务。不会自动上传授权文件。

## 已执行的测试（当前 Alpine Linux）

```sh
mkdir -p Build
cc -std=c11 -Wall -Wextra -Werror -ICore Core/ApprovalGate.c Tests/test_gate.c -o Build/test-gate
./Build/test-gate
python3 Tests/test_security.py
```

结果：76 条 C 断言通过；GCC/Clang 编译实际生产 C 核心后，504022 条随机状态/路径与源码合同断言通过。`Reports/security-results.json` 为本次结果。

**这不代表 Swift 编译、Apple ABI、UIKit 操作、原文件事务或执行引擎通过。**

## GitHub Actions 构建

将本目录内容放在仓库根目录，确保 `.github/workflows/ios-build.yml`、`Core/`、`LocalAgent/App/`、`Tests/`、`project.yml` 均存在；不要在根目录额外包一层 `LocalAgent/`。

1. 打开仓库 → Actions → `Build LocalAgent Source Prototype` → `Run workflow`。
2. Linux job 编译并测试权限核心。
3. macOS job 用 XcodeGen 生成工程，使用现有 Xcode 为真实 iPhone 构建，不使用签名凭据。
4. 成功才会生成 `LocalAgent-source-prototype-UNSIGNED.ipa`；失败时查看同一 artifact 的 `xcodebuild.log`。已在 GitHub 启动首轮：47368067296；Linux security-core 通过，macos-15 尚在排队，尚未得到 Xcode 结果。新源码需要后续实际构建；首轮可能暴露待修编译错误。
5. **UNSIGNED IPA 不能直接安装**，还需要合法证书/描述文件和兼容的重签安装流程；不提供特殊 entitlement，不要求越狱/JIT。

工作流只手动触发、仓库内容只读权限，不访问 Apple/模型密钥。GitHub macOS runner 消耗 Actions 额度，私有仓库受套餐分钟数/预算限制；不要为了本项目打开付费超额消费。

不要上传 `.p12`、`.mobileprovision`、Apple ID 密码、API Key、GitHub Token、用户项目文件或聊天数据库。

## Mac 本地构建（可选）

```sh
brew install xcodegen
xcodegen generate --spec project.yml
xcodebuild -project LocalAgent.xcodeproj -scheme LocalAgent -configuration Debug \
  -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

计划最低 iOS 17，Swift 5 模式。实际可编译性以真正 Xcode build 结果为准。

## 安全架构后续门槛

用户原件、可丢弃计算副本、控制/审批数据必须分域。运行时不直接得到原文件或审批目录的 URL/fd；禁用 guest 宿主 realfs 重挂载与不受控原生 offload。变更提案要冻结内容、绑定原件版本，经可信 UI 一次确认后由宿主事务层提交，未知结果不得自动重放。

`Reports/SECURITY_REVIEW.md` 是公开底座静态审查，不是新工程已经通过这些攻击测试；`Reports/CORE_REVIEW_STATUS.md` 列出已修正和未解决项。

## 上游与许可范围

本快照未包含或链接 OpenMinis、iSH、Codex 的二进制/执行代码，只有新写原型和来源参考。后续若集成 OpenMinis/ish-arm64，应遵守其 GPL 和 LICENSE.IOS 义务；Codex 为 Apache-2.0，其他依赖分别审查。不能将底座直接当成 MIT 闭源库。
