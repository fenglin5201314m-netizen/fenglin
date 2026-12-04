# 文件读写权限安全审查

## 结论

**OpenMinis public main 可以作为界面与执行器底座，不能视为已经实现“所有敏感文件变更必须逐次确认”。最小可信首版应采用“独立快照/暂存区 + 宿主审批代理”，而不是在 shell 命令解析或系统提示词中追加限制。**

本审查为公开源码静态核查，未在 iOS/Xcode 上构建或执行利用。固定基线：

- OpenMinis/OpenMinis：`1a71df0f381cefde80bf912b723de6f9831bc177`。
- 该提交的 `deps/ish` 子模块：OpenMinis/ish-arm64 `0fd17a135e78b7a0cf08a4f5831217bbb76ed22f`。
- `.gitmodules` 指向 `https://github.com/OpenMinis/ish-arm64.git`，分支 master；实现应固定上述提交，不应隐式追随最新 master。

**重要版本差异：当前运行中 Minis 的本地文档描述了 FileGuard/Trash 删除确认，但在本次公开基线中，`src/ios/Shared/Platform/FileGuard/` 不存在，`deps/ish/fs/fake.c` 的删除路径也未调用审批回调。不能把运行产品的文档当作公开 GPL 源码已经具备该能力的证据。** 即使文档所述版本存在，它也明确不保护内容覆盖、truncate 和原生 file_write/file_edit，仍不满足目标。

## 1. 已核实的上游入口

以下行号对应上述公开提交。

### iOS 文件夹授权

- `src/ios/Views/Settings/MountedFoldersSettingsView.swift:399–423`：`UIDocumentPickerViewController(forOpeningContentTypes: [.folder])`，通过 `UIDocumentPickerDelegate` 接收选中 URL；新增挂载配置初始 `allowWrite: true`，见约 122 行。
- `src/ios/Views/Settings/MountedFoldersManager.swift`：
  - `MountedFolderEntry.effectiveWritable`（约 54 行）为 `isWritable && userAllowWrite`；两个旧配置解码默认值均偏向允许写入，不适合安全首版。
  - `add(pickedURL:customName:userAllowWrite:)`（276 行）获取 security scope，使用 `bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)` 保存书签。iOS 此处不使用 macOS 专有的 `.withSecurityScope`。
  - `activateAll()` / `ensureActivated()` / `commitResolved(entry:url:stale:)` 负责恢复书签、处理失效并调用 `startAccessingSecurityScopedResource()`；移除挂载时平衡 `stopAccessingSecurityScopedResource()`。
  - `pushExternalMountSnapshot()`（829 行）将真实宿主 URL 下发，`readOnly: !entry.effectiveWritable`。
  - **`probeWritable(at:)`（1028 行）会真实创建 `.minis-probe-UUID` 再删除；add 和 refresh 路径会调用。** 严格“读取授权不包含任何写入”模式必须移除此探测，不能先写一个测试文件再询问。
- `src/ios/Agent/ISH/ISHExecutionCoordinator.swift`：`ExternalMountSpec`（752 行）、`setExternalMountSnapshot`、`applyExternalMountSnapshot`、`mountExternalFoldersLocked()`（977 行）把挂载传入内核。
- `src/ios/iSH/ISHKernel.m:1931`：`bindMountPath:toHostPath:readOnly:` 调用 `fakefs_bind_mount(linux_path, host_path, read_only)`。

security-scoped bookmark 是系统授予**应用进程**访问选定位置的能力，不是对每次操作的审批机制。可持久化用户读取授权、在有效期内不重复问；失效/撤销仍必须重新选择，不能承诺永不再授权。应用得到可写 scope 不等于 AI 得到写权限。

### VFS 与原生文件工具

- `deps/ish/fs/fake.h`：`fakefs_bind_mount`、`fakefs_bind_unmount`；`fakefs_set_path_translate_hook` / `fakefs_set_path_reverse_hook`。
- `deps/ish/fs/fake.c:323`：`is_under_readonly_bind_mount` 基于 guest 路径前缀与静态表检查只读；guest 作为 root 运行，单靠 0444/0555 DAC 位无效。
- `fakefs_open`（380 行）对 `O_WRONLY_ | O_RDWR_ | O_CREAT_ | O_TRUNC_ | O_APPEND_` 返回 `_EROFS`；直接 bind 路径随后调用宿主 `open(host_abs, ...)`。
- `fakefs_link` / `unlink` / `rmdir` / `rename` / `symlink` / `mknod` / `setattr` / `mkdir` 是相关路径变更入口。**已允许写的挂载没有逐次确认。** `unlink`（567 行）、`rmdir`（610 行）、`rename`（644 行）最终直接调用宿主操作。
- `src/ios/Agent/ISH/MinisFsRouter.swift` 与 `fake.c:256`：路径翻译 hook 依 `current->group->fs_context` 把 workspace/attachments/offloads/browser 指向每会话宿主目录；该 hook 优先于静态挂载表，现有回调只返回路径，不返回强制访问策略。
- `src/ios/Agent/Chat/AIChatViewModel+FileTools.swift`：`executeFileWrite`（423 行）、`executeFileEdit`（621 行）检查只读挂载后调用 `FileToolIO`，没有审批。
- `src/ios/Agent/Chat/FileToolIO.swift`：`writeData`（246 行）使用 `FileHandle` 或 `Data.write`；`editFile`（274 行）读改写。它们是宿主 Foundation I/O，**不经过 guest VFS**。`writeData` 还会先创建父目录。
- `src/ios/Views/Settings/MountedFolderCoordinator.swift:240–358`：`remove`、`move`、`copy`、`write` 使用 `requireWritable` 和 `NSFileCoordinator`，没有逐次授权。`NSFileCoordinator` 是文件提供者协调机制，不是安全审批或通用事务系统。

## 2. 不能忽略的绕过面

1. **内容写入是独立通路。** 只拦 unlink/rename 无法阻止 `> file`、Python/Node 打开覆盖、`dd`、SQLite、Git checkout 等。已有公开 main 对 writable 挂载连删除审批也没有。
2. **guest 可挂载宿主 realfs：必须优先关闭。** `deps/ish/fs/mount.c` 的 `filesystems[]` 包含 `&realfs`；`sys_mount()`（180–228 行）接受 source 字符串、查找类型后调用 `do_mount`。`deps/ish/fs/real.c:681–688` 的 `realfs_mount()` 对 `mount->source` 直接宿主 `open(..., O_DIRECTORY)`。该链路可让 guest 使用 `real` 类型重新暴露宿主路径，绕开 fakefs 前缀只读检查；实际可访问范围仍受 iOS 应用 sandbox/security scope 限制。**“只给 guest 快照”若保留此入口，仍不是隔离。** 要禁用 guest mount/umount 或移除 guest 可选的 real 类型，保留仅宿主初始化的内部 API。
3. **只读源硬链接到可写别名。** `fakefs_link:535–566` 只检查 dst 是否只读；非 hook 路径落入 `realfs_link:460` 的宿主 `linkat`。在同卷且宿主允许创建硬链接时，可能把只读挂载源文件链接到可写 guest 路径，再从别名覆盖同一 inode。应跨信任域禁止硬链接，并校验 src 和 dst，而非只看目的路径。这是源码推导，尚未运行复现。
4. **已打开 fd 和共享映射不受后续路径开关保护。** `fake.c:976` 的 `fakefs_fsetattr` 对 size 直接转 `realfs.fsetattr`；1133 行 `fakefs_fdops = realfs_fdops`，只替换 readdir。`fs/real.c` 的 `write`（190）、`pwrite`（210）、`mmap`（336）直接操作宿主 fd；共享可写 mmap 可直接改文件。此前获得的可写 fd 不会因为用户随后关闭 Allow writes 而自动失效。
5. **变更 syscall 不止 write。** `kernel/fs.c` 包括 writev/pwritev、ftruncate/fallocate、sendfile、copy_file_range；真实引用的 fd、继承/dup/SCM_RIGHTS、mmap 后 mprotect、路径别名、符号链接竞态都需要处理。仅挂 `sys_write` 或在工具调度层审批不构成完整边界。
6. **原生工具有额外宿主能力。** `src/ios/NativeOffloads/NativeOffloadUtils.m:308–340` 的 `noff_resolve_host_path` 对 app home/app-group 前缀路径直接返回，且注释明确 argv 由 native_offload 路径预先翻译到宿主。原生 FFmpeg、导出/下载/备份等工具必须逐项接入安全接口或默认关闭，不能假定 fakefs 能保护它们。本次未逐个验证所有原生 handler 的变更能力。
7. **字符串前缀不是对象身份。** 重叠挂载、真实宿主符号链接、case/Unicode 别名、根目录重选、目标在审批期间被另一 app 改动，都可能使“问的是 A、写的是 B”。原生只读判断在主线程只做标准化字符串比较，见 `MountedFolderCoordinator.comparablePaths`；不能作为最终安全判定。
8. **超时不等于取消底层写入。** `FileToolIO.run:107–130` 的超时会先返回错误，并尝试取消 coordinator；其错误语义明确承认写入仍可能完成。不能拿它实现“未回答/已拒绝绝不落盘”。

## 3. 推荐最小可强制执行方案

### 权限域

- **原件域**：用户选择的外部文件、用户已保存的输出及应用承诺保护的数据。只有宿主审批代理能修改。
- **计算域**：独立复制的只读参考快照与可写 disposable 暂存副本，供 Shell/Python/Node/Git 运算。这里的变更只是“提案”，不代表已编辑原件。
- **控制域**：授权书签、审批状态、不可变提案、审计日志、恢复日志。不得挂入 guest，也不能经原生工具任意路径接口访问。

必须在 UI 明确这一区分。如果“所有变更”字面包含临时工作文件，则不能暗中豁免工作区：需用户明确认可 disposable 计算区，或将该区的 edit/delete/rename/move 同样放入审批。不得使用“本会话/本文件夹永久允许写入”替代逐次操作审批。

### 推荐首版：不直接挂载真实外部目录

1. 用户通过 picker 授权读取并保存书签。宿主按需读取/复制到 guest 可见的独立快照；安全首版宁可禁用 live external bind，也不依赖现有 readOnly 开关。复制须是独立逻辑对象，绝不以硬链接代替；首版拒绝符号链接、特殊文件及跨根遍历。
2. 禁用 guest `mount`/`umount` 的宿主挂载能力，禁止通过其他 fs 类型、设备、proc fd 或原生 offload 获得原件/控制域的宿主 fd。现有可写外部挂载必须清除，首次启用策略应重启 guest；不能只切换 readOnly 并保留旧 fd/mmap。
3. Shell/脚本/Git 在独立可写暂存树操作；原生 file_write/file_edit 也只写暂存树。所有可产生宿主文件输出的非必要 offload 首版关闭。用户读取授权继续有效，不因每次读而弹写入审批。
4. 原生 `MutationBroker` 接收**结构化操作**，而不是 shell 字符串：create/replace/append/delete/rename/move 等。它从暂存树复制提案内容到 guest 不可达的不可变 blob，再计算 manifest/hash；必须先复制固定内容，不能审批后再读取仍可被 guest 改写的暂存文件。
5. 原生可信 UI 显示具体操作、真实 root/相对路径、源与目标、覆盖/删除数量、文本差异或二进制摘要。可以一次批准一组**完全列举并冻结的变更**，但不能批准“这条命令接下来想做什么都可以”。
6. 用户明确批准后，代理才实际写原件；拒绝、未答、审批超时、取消、后台无 UI、无会话归属均拒绝。禁止临时把真实挂载切到 writable 后重跑原命令；那会给无关并发进程一起开门。

### Broker 的最小安全合同

- 单次审批绑定：随机 request ID、会话、root bookmark ID + generation、操作集合、相对源/目标、预期原件对象身份与内容 hash、提案 blob hash、失效时间；批准结果不由模型/guest 可写文件提供。
- 状态机：`staged → awaitingApproval → approved → applying → committed/failed`；`denied/expired/cancelled` 为不可逆终态。明确 UI 事件才可从 awaitingApproval 进入 approved；比较并交换/串行 actor 防止竞态，capability 仅能消费一次。
- 默认拒绝：未知 root、未激活/失效书签、根 generation 改变、路径含逃逸/绝对路径、未支持类型、缺少可信 UI，均不落盘；不得退回普通 `FileManager` 写入。
- 操作前重新验证原件 hash/身份、父目录与根边界；内容变化则提案作废并重问。不能只用 mtime/大小判定。
- 本地可支持文件系统使用目录 fd + openat/fstatat/fstat 等、逐级拒绝符号链接及特殊对象；无法可靠处理身份/并发语义的 File Provider 首版只读。`NSFileCoordinator` 可用于协调，不可单独替代路径约束和版本检查。
- MVP 只做单个普通文件的明确替换。审批后，在目标卷写临时文件、fsync，并以平台经验证的替换机制提交，保留旧版本和恢复记录。不要宣称所有 provider 都能原子提交，也不要宣称跨卷移动或多文件变更有全局事务保证。
- 批量/跨卷/删除/目录重命名在未实现 preflight、恢复日志、部分失败处理前保持禁用；不能因其中一部分已获批就悄悄扩大操作范围。
- 审批前取消/未答必须零原件变更；已经明确批准且进入不可中断提交后，不可误报“取消成功、保证没改”。提交失败或超时需要明确的 committed/failed/unknown 待核实状态，不能自动重放。

这是应用内能力边界，不是同进程内存破坏后的 OS 隔离；iSH/native 代码内存安全漏洞属于额外威胁模型，不能声称完全抵御。

## 4. 如果以后保留 live 只读挂载

须新增统一宿主/VFS 访问策略，而非补一个删除对话框：

- 扩展路径解析结果为宿主路径/根 capability/访问模式/根 generation，不再只返回字符串。覆盖静态 bind 与 `fs_context` hook。
- 在 `struct fd`（`deps/ish/fs/fd.h`）携带不可伪造的受保护根身份与访问策略；继承、dup、fd 传递不提升权限。
- 宿主 open 前检查写意图；所有路径变更校验两端；fd write/pwrite/fsetattr/fallocate/copy/mmap 与权限升级统一拒绝受保护原件。禁止原件的共享可写映射；不能靠每次 write 弹窗拦 mmap 内存写。
- 禁止跨域硬链接；解决别名与已有 fd/mmap 撤销；guest mount 仍禁用。审批代理应使用独立宿主 API，不能把“允许”变成全局 VFS bypass 开关。

该路线比快照首版大，且需要真实 iOS 集成测试，不应包装成几行补丁已经完成。

## 5. 无 Mac/Xcode 时可交付的首个里程碑

**可以交付：独立源项目骨架 + 可执行安全核心测试 + 明确的未集成清单。不能交付或声称已有可签名 IPA/完整上游安全集成。**

优先实现与平台解耦的 manifest/path 校验、审批状态机、一次性 capability、版本冲突、不可变提案和默认拒绝；用 mock filesystem/UI 测试。Swift/iOS picker、security scope、NSFileCoordinator、Objective-C/C VFS 和原生 offload 集成留作需 Mac/Xcode/设备验证的门槛。用于测试的 Python/TypeScript 实现应标明是参考核心/合同测试，不冒充 Swift 集成结果。

上线前最低测试：

- 未答/拒绝/后台/取消/重启/重复审批/过期 capability 均不改变原件；并发 allow 与 deny 有唯一结果。
- 审批后改暂存 blob、替换原件、重选同名根、重放 request、篡改目标路径，均拒绝。
- shell 重定向、Python/Node、Git、truncate、pwrite、mmap、sendfile/copy_file_range、硬链接、符号链接、guest `mount -t real`、已有 fd、原生 file_edit 与 offload 输出都不能直接碰原件。
- 审批前后对原件内容与目录结构核验；拒绝测试不应只检查返回码。
- 单文件允许时只执行批准的那一次准确变更；失败/崩溃恢复不误重放、不静默丢失旧版本。

**推荐验收口径：首版可持续读取已授权目录的快照，可在隔离暂存区运行任意 guest 工具；对真实用户文件仅开放经过可信 UI 一次性确认的单文件替换。未审计的外部写入、批量变更、真实挂载与原生输出入口默认禁用。**

## 参考源码

- https://github.com/OpenMinis/OpenMinis/tree/1a71df0f381cefde80bf912b723de6f9831bc177
- https://github.com/OpenMinis/OpenMinis/blob/1a71df0f381cefde80bf912b723de6f9831bc177/src/ios/Views/Settings/MountedFoldersManager.swift
- https://github.com/OpenMinis/OpenMinis/blob/1a71df0f381cefde80bf912b723de6f9831bc177/src/ios/Agent/Chat/FileToolIO.swift
- https://github.com/OpenMinis/OpenMinis/blob/1a71df0f381cefde80bf912b723de6f9831bc177/src/ios/Agent/Chat/AIChatViewModel%2BFileTools.swift
- https://github.com/OpenMinis/OpenMinis/blob/1a71df0f381cefde80bf912b723de6f9831bc177/src/ios/NativeOffloads/NativeOffloadUtils.m
- https://github.com/OpenMinis/ish-arm64/blob/0fd17a135e78b7a0cf08a4f5831217bbb76ed22f/fs/fake.c
- https://github.com/OpenMinis/ish-arm64/blob/0fd17a135e78b7a0cf08a4f5831217bbb76ed22f/fs/real.c
- https://github.com/OpenMinis/ish-arm64/blob/0fd17a135e78b7a0cf08a4f5831217bbb76ed22f/fs/mount.c
- https://github.com/OpenMinis/ish-arm64/blob/0fd17a135e78b7a0cf08a4f5831217bbb76ed22f/kernel/fs.c
