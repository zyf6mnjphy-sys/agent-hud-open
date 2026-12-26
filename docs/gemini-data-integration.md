# Gemini App 数据接入：调研与实现

## 范围和事实

Gemini Desktop 1.150.3.1601 的本机 `ChatInfo2.store` 只有会话头与加密消息载荷；已检查的缓存没有明文 Token 列。本机诊断日志也未发现输入、输出 Token 计数。Desktop 二进制包含 Token 计数协议定义，但部分属于内部日志，不能据此认定消费级聊天响应一定返回计数。

原来的“本机没有消息，所以没有可采统计”结论不充分。Gemini Web 有独立的云端历史读取接口，可以补充会话元数据。开发者 Gemini API 的 usage/usageMetadata 属于开发者 API 请求，不等于 Gemini App 订阅历史；不能拿它填补此账号的数据。

## 来源分层

| 数据 | 来源 | 实现 |
| --- | --- | --- |
| 5h / 7d 额度及重置时间 | Gemini App 原生 usage GraphQL | 保留现有已验证适配 |
| 云端会话和最近活动时间 | Web batchexecute `MaZiqc` | 新增同步，分别查询置顶/普通列表 |
| 既有聊天响应的字段检查 | Web batchexecute `hNvQHb` | 有界读取样本，只保留计数字段存在性证据 |
| 本地会话元数据 | Desktop Core Data SQLite | 保留只读适配 |
| 真实 Token、模型和费用 | 需要服务端明确计数、模型与时间字段 | 当前不从任意 protobuf 数字位置猜测 |

代码仅参考公开实现揭示的协议名称与数据位置，未引入其运行时依赖或复制聊天生成实现。

协议参考：https://github.com/HanaokaYuzu/Gemini-API/blob/master/src/gemini_webapi/components/chat_mixin.py

官方 Token 定义：https://ai.google.dev/gemini-api/docs/tokens

## 身份与网络

复用用户已经明确选择的 Chrome Default Google 会话；与额度使用同一 accountId。历史请求明确指定默认账号槽位 authuser=0，与未指定账号的既有额度查询保持一致。Cookie 与页面 CSRF 值只在内存中使用，不写入缓存、命令行或诊断。只有固定 `gemini.google.com` HTTPS 目标，只允许同一主机到根路径、/app 或 /u/0/app 的最多三次规范化跳转，拒绝跨域跳转，不切换账号或浏览器。请求层给 Cookie 标注 sensitive；失败诊断只输出固定错误码。

严格允许列表仅含两个历史读取 RPC，不调用 StreamGenerate、删除、重命名、设置、登录或 Cookie 轮换。同步在后台执行，不阻塞额度返回。最短尝试间隔 5 分钟，每次每类至多 50 个会话，最多检查 5 个会话、每个至多 20 条既有历史。每个响应最多 4 MiB，每个请求超时 15 秒。达到列表上限时缓存标注 truncated，不能声称完整回溯。

## 数据保留与统计语义

个人版数据目录写入权限为 0600 的 `gemini-history.json`，通过临时文件原子替换。保存账号命名空间下的散列会话 ID、最近活动时间、采集时间和覆盖范围；不保存会话标题、正文、远端原始聊天 ID 或原始响应。

会话进入原有 HUD 会话列表。统计响应新增 `metadataSessionCount`，仅表示时间范围内最后活跃的已采云端会话。该数值与消耗 Token 的会话数分开，不伪造每轮时间、模型、小时分布或费用。账户切换时缓存 accountId 必须与当前额度账号一致，否则不导入。

`gemini-history-status.json` 区分成功、登录/权限错误、限流、协议变化及样本中是否存在明确 Token 字段。失败保留上次成功数据，不把旧数据的采集时间刷新成现在。不会以字符估算、额度百分比或开发者 API 用量替代 Gemini App 的真实 Token。

## 验证

测试覆盖：XSSI/分帧与 RPC 匹配、时间戳、账号命名空间散列、正文不落盘、拒绝从文本/数字位置推算 Token、CSRF 解析、重复会话去重、零 Token 元数据会话的持久保留、统计页独立会话计数。安装后的实际接口结果以个人数据目录中的状态文件为准；fixture 成功不等于线上接口已成功。

## 线上排查发现

仅携带 Google 通用 SID Cookie 能读取 usage GraphQL，但历史页面会跳转到登录。本机 Chrome 的 Cookie 元数据确认 Gemini 域另有 `OSID` / `__Secure-OSID` / `COMPASS`。现已将这些限定在既有 Gemini/Google 域的必需会话项加入读取列表；不枚举无关站点，不打印或保存 Cookie 值，也不调用登录或刷新凭证端点。

本机 UI 实查：Gemini 原生应用明确显示“Gemini 应用活动记录已关闭”，侧栏无历史会话。没有修改该隐私设置；不能把尚未保存的历史说成可完整回补。解析器明确区分空成功 RPC 与 RPC 认证错误（如 code 16），不会把认证失败当成“没有历史”。

## 本机验收结果（2026-11-30）

用户随后要求开启活动记录。Google 活动记录页面已确认启用，自动删除保留原有 18 个月，两项协助训练选项保持未勾选。补齐第一方会话、前端构建/会话上下文及只读列表协议兼容后，安装版实际调用返回成功：sessions=0、turnSamplesInspected=0、truncated=false，缓存权限 0600。因此这次验证证实了历史查询可访问，未声称已从真实历史样本中拿到 Token 计数；当前没有保存的历史可供回补。已安装到 /Applications/Agent HUD Personal.app，原正式版未覆盖。
