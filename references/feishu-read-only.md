# 飞书只读采集运行边界（v0.11.0）

当前正式发布版本为 v0.11.0。本文件描述其默认关闭、逐环境授权的官方只读采集合同。发布验收已在一个受控环境中完成真实轮询和安全候选草稿；目标工程群未批准机器人入群，因此事件接收保持关闭，只完成 SDK 连接探针，不声明真实群事件覆盖。

## 授权主体与本地声明

- 采集默认关闭，只接受 `identityMode=user`。私有配置绑定应用 ID、精确 OAuth scope、`provider=deepseek_chat_completions`、精确模型，以及每个显式私聊的 `open_id`/`chat_id`；稳定用户 `open_id` 与 `tenant_key` 只保存在 DPAPI OAuth 凭据中。初始化器默认建议 `deepseek-v4-flash`，但配置、声明和每次请求仍绑定操作者最终选择的精确模型。
- 实际群范围严格定义为“当前授权用户可见”与“应用/机器人已获读取权限”的交集。本地配置不能扩大真实授权。
- 消息历史与模型数据政策必须分别保存为 DPAPI `local_policy_assertion`；模型声明固定使用 `assertionType=model_data_policy`。公开创建器记录 `authority=local_operator_attestation`、Windows SID 的 SHA-256 签发者、`source=interactive_local_operator`、配置哈希、签发/生效/截止 UTC、凭据实例和对应主体绑定，有效期最长 24 小时。
- 本地声明只能证明当前 Windows 操作者作出过声明，不能证明任何组织批准。在没有可验证外部签名或等价可信来源时，不得称为“外部批准”。
- 当前候选没有接入可验证的外部批准来源，因此只提供本地声明创建器，不提供或伪装“组织批准导入器”；未来若增加导入能力，必须先定义并验证外部签名或等价可信来源。
- 飞书 OAuth、DeepSeek Key 与 HMAC Key 都有随机 `credentialInstanceId`；DeepSeek Key 固定使用 `deepseek_api_key` 凭据类型。手工 `-Force` 更换主体或 Key 生成新实例，使旧声明或同轮交接失效；正常 UAT refresh 只推进 `generation` 并保留实例。不得持久化普通秘密哈希充当凭据身份。
- `Initialize-InternDeepSeek.ps1` 是一次性迁移入口，不接受就地覆盖：既有模型或 HMAC envelope 会固定失败；后置验证失败时先恢复原配置，再删除本轮新建凭据。配置变更使旧声明失效；创建器从新配置推导声明引用而不打印。
- 首次授权向导使用 authorization_code、随机 `state`、PKCE S256 和已登记的本地 loopback 回调；通过 v2 token 端点换取令牌后立即按精确 scope 做一次显式权限缩减 refresh。App Secret、令牌、`open_id`、`tenant_key` 与到期时间只写当前用户 DPAPI，不要求在 Codex 对话或命令行参数中提供秘密。所有 `feishu_user_oauth` 写入使用同一引用锁并对 `credentialInstanceId + generation` 执行 CAS。

## 固定官方接口与传输

配置不能提供 URL、方法、查询键或请求头。生产 allowlist 只有：

- `POST /open-apis/authen/v2/oauth/token`：首次用 `grant_type=authorization_code` 与 `code_verifier` 换取 UAT；后续用 `grant_type=refresh_token` 并显式提交完整精确 scope 做权限缩减。独立凭据锁和 generation CAS 保证并发运行只有一个刷新者提交。
- `GET /open-apis/authen/v1/user_info`：在群枚举和正文读取前核验当前 UAT 的稳定 `open_id` 与 `tenant_key`；错误用户或租户立即失败关闭。
- `GET /open-apis/im/v1/chats?page_size=100&sort_type=ByCreateTimeAsc&user_id_type=open_id...`：分页枚举 access token 所代表用户所在的群；该接口本身不返回单聊，严格验证每个 `chat_id`。
- `GET /open-apis/im/v1/chats/{chat_id}?user_id_type=open_id`：核验 `chat_mode`；`group_message_type` 按官方响应合同为可选，存在时只接受已知枚举。显式私聊还必须满足 `chat_mode=p2p`/`p2p_target_id`。
- `GET /open-apis/im/v1/messages?container_id_type=chat...`：按目标日期窗口读取已逐项验证的显式私聊与逐群验证成功、应用/机器人实际可访问的普通群；单个群、页面或参与者失败只隔离该来源。

所有飞书 GET 固定发送 `Content-Type: application/json; charset=utf-8`。默认传输禁止重定向，严格保留当前调用所需的原始 JSON 与响应头，并拒绝 BOM、UTF-16、超限、重复键或畸形 JSON。原始值不得进入日志或状态。

UAT 精确最小 scope 由源码固定为 `offline_access`、`im:chat:read`、`im:message:readonly`、`im:message.p2p_msg:get_as_user`、`im:message.group_msg:get_as_user`。配置声明和 refresh 后实际 scope 都必须精确匹配；缺失任一项或出现发送、回复、转发、编辑、删除、reaction 或发布能力都失败关闭。日轮询器不得调用任何写接口、文件下载、Webhook 注册或客户端接口。

上述五项按 `StringComparer.Ordinal` 排序并使用本仓库 canonical JSON 规则计算的声明 `scopeHash` 固定为 `77edf97c4e7e1b4e47474c80f8627b2f6774d189b0ab453be8cab43fcb2df8f8`。旧 scope 集合签发的本地声明必须失效并重新创建。

## 十分钟证明与时效

内存证明使用 32 字节随机 nonce，最长十分钟，绑定规范化配置、目标日期/窗口、已核验用户/租户/应用/scope、群/私聊范围、飞书 generation/实例、DeepSeek/HMAC 凭据实例以及两类本地声明。

证明不写盘、不进入命令行或公开参数。`-Preflight` 与 `-NoPersist` 不取得状态锁、不读写 prior state。持久运行先取得正确日期运行锁并在锁内读取当前状态，使每个终态写入都受同一把锁保护。第一次正文读取、模型能力探针、每次模型提交和最终状态写入前都用新的真实 UTC 时刻重读飞书、DeepSeek、HMAC 凭据与两类声明；实例/generation 轮换、刚好到期、超过十分钟、时钟回退或解析异常均失败关闭。

## 话题完整性

chat 根消息接口可带时间窗，但 `container_id_type=thread` 不支持开始/结束时间，而且当前轮询无法发现“旧根消息上的当日新 thread 回复”。因此日轮询 allowlist 完全移除 thread 全历史能力。`group_message_type` 缺失本身不是协议错误；即使值为普通 chat，轮询也不能证明旧根话题回复完整。

轮询采用功能优先、best-effort：私聊和群聊独立，动态枚举当前用户可见群并逐群验证；普通群按日期窗口读取，单个群、话题、参与者或页面失败只降低对应来源和总状态，成功来源仍可提交模型并进入草稿。发现话题根、无法证明的旧回复或其他覆盖缺口时标记 `topicWindowStatus=unverifiable`，不得用 root-only 轮询声称完整群覆盖。

机器人能力不是“安装应用即自动读取全部群”。机器人未入群、被移除、停用、租户边界变化、外部群、特殊群或管理员策略阻断时，只把受影响范围标为不可验证并报告固定计数/状态，不输出群 ID 或群名，也不阻断其他成功私聊或群聊。

任一消息页失败、分页不完整、项目畸形或重复冲突时，只丢弃该聊天不完整前缀；其他聊天继续处理。发现 thread 边界时保留可验证的普通消息并把话题窗口标为不可验证。

## 官方长连接事件边界

第二阶段 `feishuEventReceiver` 是独立、默认关闭的严格 13 字段节点。它只接受 `transport=official_node_sdk_long_connection`、`@larksuiteoapi/node-sdk@1.70.0`、`im.message.receive_v1`、`im.message.recalled_v1`、256 条有界队列、`coverageMode=continuous_from_ready_no_backfill` 与 `editCoverage=daily_poll_reconciliation`。SDK 回调在三秒预算内只入队并返回；后台 worker 才做保义脱敏、DeepSeek 提取、严格本地校验与安全候选持久化。原始事件、消息、ID 和群名不得写入文件、日志、异常、状态或 Markdown。

事件投递使用应用身份，必须另行具备机器人能力、应用权限 `im:message.group_msg` 与 `im:message:readonly`、长连接模式、已发布的两个固定事件、必要的管理员批准和目标群机器人入群。它们与日轮询五项精确 UAT scope 分离，不能混合或互相替代。worker 仍用用户 OAuth 动态群枚举结果限定可处理群范围。

事件按 HMAC `message_id` 引用去重，撤回写入无正文 tombstone 并移除依赖候选。状态仅保存 HMAC 引用、安全候选、连接 epoch、`coverageStart`、`watermark`、序号/计数和 sticky gap。只有 SDK ready 后连续无 gap 的水位范围可称为事件覆盖；启动前历史不回填，重连、队列溢出、协议/权限/处理失败均产生 gap。固定事件合同没有编辑事件，编辑只在后续每日轮询时对账；旧话题回复、覆盖前撤回、gap 区间和两次轮询间编辑都不得声称完整。

真实运行前须从精确 `package.json` pin 生成并复核 `package-lock.json`，不得伪造 lockfile。若敏感应用权限、管理员批准或机器人入群暂不可得，应保留已验收的轮询 MVP 并报告外部阻塞；fixture 不能充当真实长连接验收。

## DeepSeek 与状态

正文读取前先用无私密内容的固定 canary 证明精确模型支持固定 DeepSeek Chat Completions JSON Object 合同。请求固定发送 `thinking.type=disabled`、`response_format.type=json_object`、`tool_choice=none`、`stream=false`，不提供 tools、MCP、文件、浏览器、代码执行或后台模式，并校验响应中的精确 model。保义脱敏替换凭据、令牌、URL 查询参数、邮箱、手机号、路径、飞书 ID、mention、配置敏感别名与注入短语，同时保留技术主题、动作、问题和结果。

DeepSeek 没有公开的 `store=false`、ZDR、organization/project 或无工具严格 JSON Schema 保证，JSON Object 模式也不等同于服务端严格 schema。模型可抽象释义，但所有输出都作为不可信数据，必须经本地严格 JSON、schema、枚举、消息引用、长度、敏感残留与完整原文复现检查；任何不匹配均拒收。受控真实验收前，操作者必须明确接受 DeepSeek 默认磁盘缓存、精确保留期未知与公开数据政策，并在配置中绑定 `dataPolicyMode=deepseek_public_data_policy_accepted`、`dataPolicyAccepted=true` 和非空 `dataPolicyAssertionReference`。这些字段和本地声明不构成 ZDR 或外部批准。

按日状态为严格 UTF-8 JSON `schemaVersion=2`，只保存 HMAC 引用、固定计数和安全候选。包装器生成 256 位随机 `runId`，collector 再生成 32 字节 nonce，并用当前 HMAC Key 签名一次性交接；签名绑定日期、窗口、配置哈希、完整状态摘要、state 哈希、飞书 generation/实例、DeepSeek/HMAC 实例及声明摘要。交接路径只能由 `runId` 派生到 Windows Known Folder `LocalApplicationData\\intern-skill\\run-handoffs-v1` 固定根目录，不读取可覆盖的 `LOCALAPPDATA` 环境变量，也不接受调用者路径。根、pending、consumed 三个目录都必须由当前 SID 拥有并采用受保护且不向其他 SID 开放的私有 DACL；每次叶文件操作期间同时持有并复核稳定的原生目录句柄。生成器再原子创建由 `runId + nonce` 定位并绑定全部运行字段的 consumed 记录。在受控存储未被同一 Windows 用户篡改时，复制旧交接、运行中目录或叶文件替换、字段替换、并发消费、凭据轮换或 collector/generator 间 state 替换均失败关闭。此处是明确降级的完整性边界：同一 Windows 用户可在两次调用之间删除账本或替换用户级存储根，因此本版本不声称抵御该主体的持久复制重放；无条件保证需要独立受管服务或不可变存储，本路径 B 未实现。公开 `FeishuStatusOverride` 不存在。无认证交接的独立生成器不读取 v0.11 快照；v0.10 手工沟通记录读取不受此门控制。

DPAPI envelope 的额外熵绑定 schema 版本、类型和引用名。用户 OAuth、两类本地声明、DeepSeek Key 与 HMAC Key 不得出现在配置、状态、日志、异常、CLI 输出、计划任务 XML 或 Markdown 中。

## 官方合同依据

- [获取用户信息](https://open.feishu.cn/document/uAjLw4CM/ukTMukTMukTM/reference/authen-v1/user_info/get)：UAT 调用、`GET /open-apis/authen/v1/user_info` 与必需的 JSON Content-Type。
- [刷新用户访问令牌](https://open.feishu.cn/document/authentication-management/access-token/refresh-user-access-token?lang=zh-CN)：`offline_access` 与 refresh token 轮换。
- [获取群列表](https://open.feishu.cn/document/server-docs/group/chat/list?lang=zh-CN)、[获取会话信息](https://open.feishu.cn/document/server-docs/group/chat/get-2)、[获取会话历史消息](https://open.feishu.cn/document/server-docs/im-v1/message/list) 与 [话题概述](https://open.feishu.cn/document/im-v1/message/thread-introduction)：群枚举、会话类型、chat 时间窗与 thread 时间窗缺口。
- [长连接接收事件](https://open.feishu.cn/document/server-docs/event-subscription-guide/event-subscription-configure-/request-url-configuration-case?lang=zh-CN)、[接收消息事件](https://open.feishu.cn/document/server-docs/im-v1/message/events/receive?lang=zh-CN)、[消息撤回事件](https://open.feishu.cn/document/uAjLw4CM/ukTMukTMukTM/reference/im-v1/message/events/recalled) 与 [官方 Node SDK](https://github.com/larksuite/node-sdk)：固定长连接、receive/recalled、快速回调与 SDK 合同。
- [DeepSeek API 文档](https://api-docs.deepseek.com/)、[创建 Chat Completion](https://api-docs.deepseek.com/api/create-chat-completion) 与 [JSON Output](https://api-docs.deepseek.com/guides/json_mode/)：固定 Chat Completions、Bearer Key、JSON Object 模式，以及 JSON 提示和空内容边界。
- [DeepSeek 磁盘上下文缓存](https://api-docs.deepseek.com/guides/kv_cache/)、[开放平台服务条款](https://cdn.deepseek.com/policies/en-US/deepseek-open-platform-terms-of-service.html) 与 [隐私政策](https://cdn.deepseek.com/policies/en-US/deepseek-privacy-policy.html)：默认磁盘缓存和受控真实验收前的数据政策确认依据；这些公开页面不提供 `store=false`、ZDR、organization/project 或无工具严格 JSON Schema 保证。

## 创建命令与验收边界

在另行授权的真实环境，先在本地终端与浏览器完成首次 OAuth，再逐项配置私聊映射。官方没有稳定的“只读发现全部私聊 chat_id”路径，因此必须由用户本地提供 `open_id + chat_id + mentor/peer`，向导只调用会话元数据核验 `p2p_target_id`，绝不通过发送消息发现会话：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Initialize-FeishuOAuth.ps1 -ConfigPath references/config.local.json
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Initialize-FeishuDirectChats.ps1 -ConfigPath references/config.local.json
```

随后在本地交互终端确认允许 DeepSeek 处理这些消息，并明确接受默认磁盘缓存、精确保留期未知与公开数据政策。向导隐藏读取 DeepSeek Key，默认建议 `deepseek-v4-flash` 并绑定操作者最终选择的精确模型；内部随机生成 HMAC，将 `deepseek_api_key` 与 HMAC 分别写入当前用户 DPAPI，再原子绑定私有配置：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Initialize-InternDeepSeek.ps1 -ConfigPath references/config.local.json
```

配置最终确定后，用以下命令创建本地操作者声明；创建器从已验证私有配置推导对应引用且不打印，命令行不接收数据政策正文、用户或凭据值：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/New-InternLocalPolicyAssertion.ps1 -ConfigPath references/config.local.json -AssertionType message_history
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/New-InternLocalPolicyAssertion.ps1 -ConfigPath references/config.local.json -AssertionType model_data_policy
```

创建后重新运行 `-Preflight`。`-NoPersist` 可直接调用 collector；持久采集必须通过 `scripts/Invoke-InternDailyScheduledRun.ps1` 一次性编排采集与生成。`loaded`、`no_messages`，以及至少包含一条成功来源安全候选的 `partial` 都可通过认证 handoff 进入本轮草稿；失败状态不得复用旧候选。

首次真实轮询草稿成功后，再按以下顺序准备长连接；配置改变后必须重建两类本地策略声明：

```powershell
npm ci --ignore-scripts --no-audit --no-fund
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Start-FeishuEventReceiver.ps1 -ConfigPath references/config.local.json -ConnectionProbe
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Initialize-FeishuEventReceiver.ps1 -ConfigPath references/config.local.json
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Start-FeishuEventReceiver.ps1 -ConfigPath references/config.local.json
```

固定调度为 `18:00`、`Asia/Shanghai`、`same_day`，默认只预览；`-Apply` 需要另行明确授权。真实 OAuth、机器人入群/读取权限、事件应用权限与发布、连续水位、DeepSeek 精确模型能力，以及第三方处理、默认磁盘缓存、未知精确保留期和公开数据政策接受状态，仍需受控真实环境中的明确授权与核验。离线通过不得表述为已发布、已安装或已完成真实验收。
