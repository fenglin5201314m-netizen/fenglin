# 服务商配置卡片 0.2.1

用户截图作为外观参考，不是从Minis读取设置/密钥；仅改独立LocalAgent项目。

## 实现

- 自适应深浅色、大圆角卡片、44pt返回/添加/关闭、服务商列表/详情/独立保存确认。
- label/baseURL/appendV1/model持久化JSON，最多24项/256KiB；密钥不进入JSON，只保存Keychain引用。
- 旧版API配置迁移引用原api-key；原UserDefaults不删除。多个服务商选择由持久化selectedID绑定。
- 更新密钥使用新随机credentialID，避免元数据失败时破坏旧密钥；若元数据保存失败可能遗留未引用Keychain项（不自动删除，不冒充事务原子），后续需受控清理方案。
- 仅主机HTTPS，拒绝userinfo/query/fragment/控制字符/路径逃逸/Responses路径。版本附加开关真实参与地址解析，已有v1不重复，完整chat/completions原样；关闭且空地址将不附加v1，界面显示实际URL。
- 新保存前显示完整请求地址及保留旧Key改服务地址的警告；未请求网络/验证真实Key/查询模型。
- 模型请求固定选中配置和Key账号，不从其他服务商fallback；读取配置失败禁止发送。
- Keychain存在检查不读取值到界面；眼睛仅显示本次输入，失活/离页清草稿；既有Key不回读/不显示部分值。

## 测试与边界

Mac实际Swift provider测试41项通过（URL规则/配置回环/旧版迁移/密钥引用），旧conversation15/Codex151/C76+504022回归保持；iOS16源码合同58项。

编译不等于Keychain/实际网络/升级设备通过。模拟器导航覆盖打开列表/新增页/检查地址开关/模型保存按钮/空密钥禁止保存/取消，不使用真实密钥、不发送网络消息。

文件审批gate/broker/SafeFileIO/FileReadWorker/CodexProtocol/ConversationArchive原字节保持；原件提交与guest执行仍未启用。未添加语音、模型查询、Responses或手机终端的空壳开关。
