# codex 0.3.0 — iOS16 附件/Skills 开发版

按用户命名显示为小写 **codex**，非 OpenAI 官方应用。内部工程/Bundle ID/Keychain与历史路径保留LocalAgent，避免升级丢失配置。**当前仍未调用上官方Codex CLI，不是完整CLI原生外壳成品**；官方CLI是AI编程代理核心，底层还需要本机Linux/Shell运行环境。下一核心里程碑是实际CLI执行链路，不以页面功能数量代替。

## 0.3.0 新增源码与构建中功能

- 聊天“＋”菜单：添加文件、选择照片和视频（系统UIDocumentPicker/PHPicker，只处理选中项，不请求全相册）。
- 附件只读复制进App私有目录，最多4个/单16MiB，目录总128项/256MiB；导入不发送不执行，也不修改原文件。
- 文本（最多256KiB）/图片（缩图重编码JPEG去EXIF/GPS）准备后冻结；发送前审阅精确服务地址、模型、文件名/大小/本地副本摘要、启用技能及会话上下文，二分钟一次性确认。视频和二进制目前只导入本地，不能直接发送理解，明确拒绝。
- Skills仅导入用户审阅的单个SKILL.md/.md/.txt（64KiB），默认关闭、启用再确认，后续发送前审阅。不执行脚本/assets/dependencies，没有MCP工具路由，不宣称Minis所有插件已完成。
- 文件访问页只尝试用户输入路径的已有可读权限，读取被拒就系统手动选文件。**没有嵌入worse_query、跨沙盒token或全盘扫描**；iOS16基线不能把WQFiles26/27路径当通用权限。
- 新增独立终端依赖构建探针：固定ish-arm64 SHA、JIT关闭、iPhoneOS16静态库/VDSO/固定Alpine镜像；只是编译/链接探针，不启动解释器、Shell或CLI。初轮缺少分拆lld已修正；结果以对应终端workflow为准。
- 首轮0.3.0(9)真实Xcode构建已通过；当前命名和新附件菜单导航仍需新一轮测试。不可据此称照片/FileProvider/真实模型多模态/终端运行通过。

## 历史0.2.2 服务商模型选择

## 0.2.2 获取和选择服务商模型

配置页填写地址和API Key后，点“获取服务商模型”，核对实际GET /models地址并确认，再从返回目录搜索/选择模型；选择只填写草稿模型ID，仍需保存配置。既有Key留空按当前编辑的服务商读取，改地址保留Key必须核对接收方。手动填写保留；404/403/不支持目录时不清空已有模型。

- 只读真实`data[].id`，不预设生产模型，列表不代表调用权限/可用性/ChatCompletions支持。
- 最多1MiB、2048行、ID256UTF8字节，去重、拒绝坏编码/控制字符；不跟分页/重定向，无Cookie/缓存，25s截止。
- 点击获取明确确认，冻结URL/服务商/账号/输入Key摘要120s；改地址/v1/Key/失活/离页/取消使请求和结果作废，旧回调不覆盖。
- API Key只发到所确认的HTTPS服务，GET无聊天内容、不调用推理；不读取截图里的真实密钥或向截图服务实际发测试请求。
- 实际Mac URLProtocol离线测试57项通过，真实iPhone目标Xcode编译通过；模拟器UI使用专用.invalid测试域与DEBUG-only假响应，不能冒充真实服务商目录验收。
- 0.2.2(8)/run47462750374安全核心、iPhone构建、原生UI导航全部通过；模拟器三条测试218.683秒/0失败，覆盖确认取消、离线获取、搜索、点选回填和取消编辑。测试数据为离线.invalid夹具，不冒充实际服务商模型。
- 文件权限与终端/Codex执行边界不变；本版仍没有手机内终端。

## 0.2.1 服务商设置更新

- 参照用户提供的样式重做设置页：原生圆角卡片、AI服务商列表、标签/API Key/自定义API地址/自动附加v1/模型ID配置。
- 支持多个服务商独立保存和切换；仅有 Chat Completions，不显示虚构模型数量、Responses或语音能力。
- 绿色圆点只表示已有密钥，明确不是联网成功。保存不查询模型、不发测试请求；眼睛只显示本次输入，既有Key不回显。
- URL可留空使用官方基础地址；按开关决定是否附加/v1，完整chat/completions路径保持原样。仅HTTPS，无URL账号/查询参数/片段/跳转。
- 原0.2.0的endpoint/model及Keychain旧account以引用方式迁移，不复制真实密钥到JSON。新Key使用独立随机Keychain账号，保存失败不覆盖旧Key。
- 0.2.1构建run47449190475的security/iOS/native-ui全部成功：provider Swift测试41项通过；iPhone16模拟器暗色模式两条导航测试66.476秒/0失败，已实际查看服务商列表、配置页和模型/保存区截图。这不是iOS16真机或真实密钥联网验收。
- **当前仍没有手机内终端/Linux执行环境**；用户已确认这是后续希望实现的能力，不是远程云电脑。配置页改版不代表Codex/Shell已接通。

以下为继承的0.2.0基础范围：

最低部署目标 **iOS 16.0**。这是独立开发中的原生 iOS App，不是 OpenAI 官方应用，也不是完整 Codex 已移植。用户明确选择以 [openai/codex](https://github.com/openai/codex) 为功能和协议来源，不采用安卓项目。

## 新版界面

- 打开就是对话主页，取消旧四标签首页；自适应浅/深色、底部圆角输入区、模型和项目菜单。
- 侧栏提供最近会话、项目与文件、设置和活动；每个辅助页有明确完成按钮。
- 真实多会话保存/切换，保留旧 `chat.json` 迁移副本，不自动删除历史。停止回复保留已接收部分。
- 代码围栏使用纯文本等宽渲染，消息仅在用户点击后复制；不把模型文本渲染成可执行网页。
- 首页小字注明“API 对话 · Codex 引擎待接入”，详细安全说明不再铺满首页。选项目不会自动上传文件。

## 官方 Codex 适配的准确范围

`Core/CodexProtocol.swift` 使用 Codex0.174.0 官方 schema 定义 app-server stdio 消息，包含：

- initialize/initialized；thread/start/list/resume；turn/start/interrupt。
- request/response/notification/error 分类，UTF-8 按字节有界输入，行上限256KiB、输入累计8MiB。
- 只读 sandbox 默认，approvalPolicy 为untrusted/on-request；命令/文件审批当前只有单次拒绝，不提供允许全部。
- 独立 Swift 协议测试151项通过；协议构造不代表引擎已经接通。

**当前发送消息仍调用用户配置的 HTTPS Chat Completions 服务，不是 Codex thread。IPA 中没有 Linux/Codex 执行引擎，没有 MCP/插件/skills 或 ChatGPT 登录；不能用协议测试冒充完整官方功能通过。** 具体映射见 `Reports/CODEX_FUNCTION_MAP.md`。

## 文件安全规则

- 通过系统目录选择器授权，持久书签；独立actor只读枚举/读取，不做写入探测、不自动上传。
- UTF-8文本编辑上限2MiB，列表返回最多1000条，枚举扫描最多5000项；拒绝符号链接/特殊文件和路径逃逸。
- 修改/删除原件提案必须经过独立确认，凭据绑定请求/工作区/内容、两分钟过期、一次消费。拒绝/关闭/失活不批准。
- **自动原件修改和删除仍硬禁用**。没有可通过翻转布尔值启用的旧rename试验事务。
- “审阅并另存副本”冻结内容后调用系统FileExporter，用户自行选目标/保存；默认edited-文件名。如果用户主动选择覆盖，系统可能替换目标。它不是自动原件提交事务。
- Shell/Python/Node/Git等任意执行尚未接入；不会关闭安全模式、回退到宿主命令执行或远程服务器代跑。

## 构建与测试证据

首轮iOS16构建 https://github.com/fenglin5201314m-netizen/fenglin/actions/runs/47381281254 已成功：Xcode16.4/SDK18.5，arm64 iOS16 target，版本0.2.0(3)。

- 实际生产C：76断言；GCC/Clang随机状态/路径504022断言。
- iOS16源码合同54项（只作源码检查，不能替代SDK编译）。
- Swift会话存储15断言；官方Codex协议151项。
- 新增XCUITest实际启动模拟器并检查主页/侧栏/设置/项目/会话，收集原生截图；以相应Actions任务结果为准，不预先宣称通过。

**iOS16最低目标编译不等于已在真实iOS16设备验收。** 文件提供者、Keychain、真实模型SSE、旋转/键盘/后台、安全提交和重签安装均需分别测试。

## GitHub Actions

本目录内容位于仓库根；Actions → `Build LocalAgent Source Prototype` → Run workflow。仅手动触发、contents:read，标准macos-15-intel，不使用AppleID、证书或模型密钥。

- `security-core`：C生产核心与源码合同。
- `ios-unsigned`：独立Swift测试、XcodeGen生成、iPhone Release构建、未签名IPA与日志。
- `native-ui`：模拟器原生导航测试、xcresult和真实截图附件。

UNSIGNED IPA没有开发签名和描述文件，不能直接点击安装。需要用户合法证书/描述文件和兼容的重签方式；不要将.p12、Apple ID、API Key、Token、项目文件或用户聊天数据上传仓库。

## 本地Mac构建

```sh
brew install xcodegen
xcodegen generate --spec project.yml
xcodebuild -project LocalAgent.xcodeproj -scheme LocalAgent -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

Swift5模式，最低iOS16。模拟器测试需可用iPhone runtime。

## 来源与后续门槛

新写原生界面和协议适配；未包含/链接OpenMinis、iSH或官方Codex二进制。Codex为Apache-2.0；后续若集成OpenMinis/ish-arm64须遵守GPL/LICENCE.IOS及依赖许可。不能将可复用底座当成MIT闭源库。

后续重点：本机64位Linux执行器与原件/计算/控制分域、guest宿主realfs/offload/fd/mmap/hardlink封锁、真实app-server握手与工具回合、原文件版本/恢复日志和可信审批后提交。未完成前保持默认拒绝，不虚构命令结果。
