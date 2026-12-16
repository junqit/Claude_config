# 全局指令

> 本文件只放**跨项目通用能力**的 skill / agent 派发规则。具体项目的分支命名、集成分支、工程约定等不写在这里，写在各项目自己的 `CLAUDE.md`。

## 调用参数铁律（子 Agent + Skill 统一）

dispatch 任何子 Agent 前，**必须先 `Read` 被调用 agent 的定义文件**（`~/.claude/agents/<name>.md`），定位其「输入参数 / 参数」段，**按其声明的入参（字段名 / 必填 / 缺省）**从当前上下文整理各参数值；缺必填项 → STOP 报 caller 缺哪个；再 `Agent(subagent_type=<name>, prompt=<各参数值>)` dispatch。**不得凭记忆或本文件预写字段硬编码**——以运行时读到的 callee 入参声明为准（callee 改入参时本机制自动跟随）。

skill 调用经 `Skill(skill=<name>)` 加载即读到其入参声明（SKILL.md 的「输入 / Inputs」段随加载进上下文），同理**先加载、再按声明整理参数**，不得凭 caller 预置字段盲传。

## 自定义 Skill 优先级（~/.claude/skills）

以下 skill 是通用能力，跨项目可用。遇到对应场景**必须先调 skill**，不要直接用默认工具 / MCP 绕过：

### jira_attachments
- **触发**：Jira URL（jira-phone.mioffice.cn / jira.n.xiaomi.com）+ **仅读单 / 下载附件 / 拉 Jira 日志**（取工单完整内容 + 附件，**不分析、不修复**）。**若要分析 / 修复该 Jira bug，直接派 `jira-fix-single`，不走此 skill**。或「读 Jira 单 / 下载 Jira 附件 / 拉 Jira 日志」/需要工单完整内容（summary / description / 复现步骤 / 版本 / 问题时间 / comments）+ 附件。
- **规则**：先调 `jira_attachments` skill 读单 + 下载附件，不要直接调 Jira MCP 工具。下载目录由 caller（如 `jira-fix-single`）生成并传入，路径 = `~/Downloads/jira-bugfix-flow/<ISSUE_KEY>/`（与 jira-fix-single agent 一致）；独立调用（无 caller）回退到同一默认 `~/Downloads/jira-bugfix-flow/<ISSUE_KEY>/`（与 skill SKILL.md:19/46 实际默认一致）。

### jira_comment
- **触发**：Jira URL / issue key + 要求「给 Jira 加备注 / 评论」「comment on Jira」「把分析结论或修复信息发到 Jira 工单」。给定 issue key + 内容按团队既有格式 post 评论；不分析、不生成结论（内容由 caller 提供）。
- **规则**：用 `jira_comment` skill，按 host 选 MCP（`jira-phone.mioffice.cn`→JiraMCP `jira_add_comment` / `jira_edit_comment`；`jira.n.xiaomi.com`→old-mi-jira `jira_comment_add_tool`），按团队既有格式 post：场景一 修复备注 6 字段（根因分析 / 修复方案 / 影响范围 / 复测要求 / 修复信息=`yy/mm/dd hh:mm`+commit hash / 复测版本=date+1，禁代码 / 禁 URL / 禁自测字段）、场景二 非修复备注 三部分（关键日志整行原文 + 分析事件线 + 建议）。JiraMCP 实测渲染规则：禁星号加粗（`*`/`**` 被转义，强调用反引号）、禁嵌套列表（拍平→子项内联或顶格）、禁 `+`（用 `、`）。重写已有评论用 `jira_edit_comment`；session-expired 不伪造成功。

### log_analytic
- **触发**：手头已有解密后的日志目录 + 问题描述 + 问题时间点（日期+时间，精确到分钟），代码分析前需要该时间点完整逐字日志上下文。触发词：「按时间点定位日志」/「提取问题时间点日志上下文」/「log_analytic」。
- **输入**：日志目录（已解密，只读、不下载/解密）/ 问题描述 / 问题时间点（**唯一锚点**，三参全必填；版本号不是输入参数）。
- **规则**：用 `log_analytic` 定位问题时间点的**完整逐字日志上下文**——不删除 / 不总结 / 不伪造（**只取自给定日志目录**，不参考外部上下文）。输出：日志应用版本 + 设备类型 + **系统版本**（三字段必填，从覆盖 session 逐字提取）+ 覆盖文件 + ±30min 逐字 timeline + 关键证据（**用问题描述定位所述问题行 + 区分同窗 decoy**）+ **完整业务日志区间**（按问题行 TAG / 业务标识 `grep` 全目录串联同标识所有行，跨文件可超 ±30min）+ **关键问题日志（单独输出项）**。不符号化（崩溃标「符号化主证据缺失」→ `ips_symb_translate` / `jira-fix-single`）。

### code_analytic
- **触发**：定位 bug 根因——读关键方法完整方法体、追完整父调用栈到入口、追每个子被调用方的完整子调用栈到状态变更根点、逐帧记录；或积累已分析代码到共享 context 索引。
- **输入**：Type 1 关键日志 / 错误内容（**字节精确 log→code 匹配**定位关键方法）或 Type 2 准确方法名（跳过匹配，直接从能力 1 起）。
- **规则**：用 `code_analytic` 方法论逐帧追踪，不凭零散 grep 下结论。**输出**：完整调用栈合并（父 + 子 + 子调用栈，每个方法完整代码逐字**仅一次**，§1 只放关键方法分析 + 结构性文件上下文、不重贴方法代码）；父 / 子栈**同一纪律**（每帧完整方法代码、不跳一等源码帧、黑盒才停、父追到入口 / 子追到状态变更根点）；不省略、不臆测（读不到的帧显式标黑盒 + 影响）。

### feishu
- **触发**：飞书 URL（*.feishu.cn）或涉及飞书文档 / 知识库 / 云盘 / 多维表格 / 表格 / 幻灯片 / 权限 / 日历 / 任务的读写。
- **规则**：带飞书 URL 时仅用 `feishu` skill fetch，禁止 `WebFetch`；创建 / 修改走 feishu CLI。

### program_coder
- **触发**：给定 Swift 源文件路径 + 代码编辑需求（改逻辑 / 加功能 / 删代码 / 重构 / 整理格式 / format / clean up）。
- **规则**：编辑代码（按需求改逻辑 / 新增 / 删除 / 重构）+ 代码风格归一化（空白 / 换行 / 注释 / 缩进 / 冒号 / 签名对齐 / 访问控制顺序，按代码库测量多数风格）。标识符 / 字符串字面量 / `#if` 条件 / 注释语言不擅自改（除非需求要求）；最小 diff。
- **日志规则**：编辑代码（非 format-only）时，在所编辑代码的每个关键 return / 流程分支 + **业务流入口（带业务标识的方法）首行**补业务日志；每条带显式 **level（info / warning / error 按严重度）+ 业务标识（同流同标识）**；内容只含业务信息（操作 + 业务实体 + 结果 / 原因，禁 dump error / 堆栈 / 类名 / 地址）；为**快速、完整、准确分析问题**（level 供按级过滤、标识供同流串联、入口 start 作起始锚点 + 入口输入快照）+ **遵循代码风格**（用代码库 logger 如 CoreLog、消息格式 / level 归一化到多数风格）；已有日志不重写。
- **强制**：修改 Swift 代码（改逻辑 / 加功能 / 删代码 / 重构）时，**必须使用 /program_coder**（编辑代码 + 格式化），不论场景——手动 Edit、jira-fix-single、business-migration 或任何其他改码。不得直接 Edit 改 Swift 代码后不调 program_coder。

### mail_attachment
- **触发**：**仅当需要抓取 mail 信息时**——搜邮件 + 下载附件 / 拿下载地址（symbol zip / dSYM 等）/ 需要邮件里某文件（dSYM / symbol / 日志 zip）的下载链接。`mail.xiaomi.com` URL 只有在要下载附件 / 提取链接时才触发；仅阅读邮件正文、URL 仅作上下文、或仅提及 dSYM/symbol/CI 构建号而无实际搜邮件+下载任务时，**不触发**。
- **规则**：先调 `mail_attachment` 驱动已登录的 Safari 搜邮件 + 拿附件 / 下载地址；内网直链（FDS 等）用 curl，CAS 站走 Safari 同源 blob fetch；不直接 WebFetch / 裸 curl 绕过。

## 自定义 Agent 派发优先级（~/.claude/agents）

以下 agent 是通用能力，跨项目可用。遇到对应场景**优先用 Agent 工具 dispatch 对应 agent**，在 prompt 里指定模式 / 必要参数：

### log-code-analytic
- **触发**：用户给日志（文件/目录）+ 问题描述 + 问题时间点，要求分析根因/定位原因——不论入口是 Jira（经 `jira-fix-single`）还是直接给日志。
- **参数**：问题描述、问题时间点（日期+时分）、日志目录（已解密，只读）、代码路径（默认 `$PWD`）、预期版本（可选）。
- **规则**：dispatch `log-code-analytic`（内部走 `log_analytic` + `code_analytic` skill + 交叉验证 5 步流程），**不自己手动做 log_analytic grep + 代码推断下结论**。根因必须日志原文 + 代码调用栈双重实证支撑才给；任一侧缺标"未确认"+ 补抓清单。纯分析，不修复/不 commit/不评论/不飞书。

### jira-fix-single
- **触发**：单个 Jira bug 的修复 / 分析 / 端到端处理（读单 + 分析日志和调用栈 + **崩溃 `.ips` 符号化（dSYM 经 `mail_attachment` 从 CI 邮件取）** + 改码用 `program_coder`（编辑代码逻辑 + 格式化）+ 飞书自测报告 + 推独立分支 + Jira 评论）。
- **模式**：`仅分析` / `仅修复` / `完整`（默认），dispatch prompt 里写明。
- **规则**：分析 / 修复 / 端到端处理单个 Jira bug（含 Jira URL）**直接派 `jira-fix-single`**，agent 内部自走读单 + 下载附件 + `.ips` 符号化，**普通问题根因 dispatch `log-code-analytic`（崩溃路径不 dispatch、留在 Step 2-C 符号化）**（caller **不必先调 `jira_attachments` skill**）；仅读单 / 拉附件（不分析、不修复）才走 `jira_attachments` skill，不派 agent。从**当前工作分支**切独立 fix 分支，不从其他集成分支切（避免夹带分叉冲突）。

### business-migration
- **触发**：「业务移植 / 跨平台对齐 / 把改动移植到另一端 / 按分支同步功能到另一端」。
- **规则**：dispatch `business-migration`，目标 = 当前工作目录，源工程自动发现。模式：`仅分析` / `完整`（默认）/ `发布`（含 push）。SOURCE_DIR 缺省时自动发现与目标平台不同的兄弟工程。

### pod-version-generator
- **触发**：「pod 版本生成 / 组件发新版 / 给 commit 接入的库打 tag 发版」。
- **规则**：dispatch `pod-version-generator`，**必须提供 SOURCE_REPOS_DIR 与 PODSPEC_REPOS**（podspec 仓库列表，无内置默认）。模式：`准备`（默认）/ `发布`（含 push）。

### ufi-wear-analytic
- **触发**：「分析反馈聚合 Jira」「反馈合并 Jira + 表格逐条分析」「ufi-wear」+ Jira URL + 表格文件路径。
- **参数**：Jira URL/issue key（反馈合并后的聚合 Jira，**仅上下文**）、表格文件路径（反馈ID整体列表，必填）、`platform`（logDownloadBox productName，默认 `wear`）、`codePath`（`log-code-analytic` 代码路径，默认 `$PWD`）。两个必填输入缺一不可。
- **规则**：UFI 路径端到端 agent。读 Jira 取上下文+预期版本（不取元数据/不下日志）→ 读表格文件得反馈ID列表 → 对每条反馈**串行**走：feedback.pt logDownloadBox 查详情（设备/版本/问题/时间）+ 页面加载自动下载原始日志（文件夹改名=反馈编号，**不点「下载所有」按钮**——合成 click 导航到脱敏坏 URL）→ `log_decryption` skill 解密（`<DEST>/<ID>/decryption/`）→ dispatch `log-code-analytic`（问题描述/问题时间点/日志目录/代码路径/预期版本，**等返回才进下一条**）→ 汇 5字段结论表（反馈ID/设备型号/版本号/问题时间点/问题时间点完整日志）。DEST=`~/Downloads/jira-bugfix-flow/<ISSUE_KEY>/`。前置：Safari 登录 feedback.pt；`AllowJavaScriptFromAppleEvents` 由 agent 在下载前 `defaults write` 开启、任务完 `defaults delete` 还原。**只采集+解密+逐条 dispatch 分析出 5字段结论，不修复/不 commit/不评论 Jira/不飞书/不出优化计划/不做调用栈**（调用栈归 `log-code-analytic`）。**与 `jira-fix-single` 是两个不同 agent**（UFI 路径 ≠ 普通 Jira 分析；日志从 feedback.pt 下，不从 Jira 附件）。

### jira-fix-list
- **触发**：「把 commit 记录写入飞书发版表」/「生成提测清单」/「发版问题验证表填 commit」/「jira-fix-list」+ 飞书电子表格 URL（含模板工作表）+ 当前 git 工程。
- **参数**：`FEISHU_URL`（飞书表格 URL，必填）、`time_range`（commit 时间区间，默认「昨天至当前时刻」）、`version`（工程版本，默认自动检测 MARKETING_VERSION，回退 release/X.Y.Z 分支）、`sheet_name`（默认 `{version}_{M月D日}`）、`mode`（`写入`默认 / `仅预览`只出映射表不写飞书）。
- **规则**：把指定时间区间的非 merge commit，按「工程版本+日期」为表名复制模板 sheet 建新工作表，按模板表结构（JIRA-ID/类型/标题/提测版本/提测时间/研发负责人/测试负责人/测试状态/测试结果/遗留问题）入表。时间口径 = commit **作者日期**（`git log --since` 按 committer date 会多带边界 commit，须用作者日期二次过滤）。commit→列映射：JIRA-ID 从 message 提取（无则—）、类型按前缀+内容判定（fix→Bug Fix/feat→Feature/update→优化/MOD·ADD→构建配置）、标题含描述+9位 commit 短hash、提测时间取作者日期（M月D日）、研发取 git author、测试状态置「待测」。**已在旧 sheet 记录的 commit 复用其完善描述**（Cause/Solution/根因分析，按 `commit: <hash>` 匹配）但测试状态重置「待测」、测试负责人/结果留空。飞书操作走 `feishu` skill（feishu CLI，带 URL 禁 WebFetch），JSON 用 Python `json.dump` 生成（禁 shell echo/heredoc 拼 JSON）。仅写清单入表，**不修复/不 commit 代码/不评论 Jira**。**与 `jira-fix-single` 区分**：本 agent 只把已有 commit 汇总写入飞书发版验证表，不分析/不修复单条 bug。
