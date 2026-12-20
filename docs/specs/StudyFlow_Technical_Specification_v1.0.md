# StudyFlow 技术规格说明书 v1.0

**项目类型：** 原生 macOS 个人学习数据分析应用  
**文档状态：** 开发基线（Development Baseline）  
**目标平台：** Apple Silicon Mac  
**建议最低系统版本：** macOS 14  
**技术栈：** Swift、SwiftUI、Swift Charts、Foundation、Codable、CryptoKit  
**架构原则：** Local-first、File-driven、Production / Staging / Backup 隔离

---

## 0. 给 Codex 的执行说明

本文件是 StudyFlow v1.0 的产品与技术基线。请先检查当前工作目录和已有项目，再按本文档实施。若目录中已有代码，应优先增量修改，不得无理由重建项目。

### 0.1 执行原则

1. 严格遵守本文档确定的产品范围和数据安全边界。
2. 不擅自引入数据库、后端服务、网络 API、账号系统、AI API、云同步或第三方图表库。
3. 不擅自增加复杂审批、风险评分或多余工作流。
4. 普通有效提案自动提交；不要求用户确认普通新增、修改或删除。
5. 任何正式数据变更前，必须完成完整备份。
6. AI 提案只能进入 Staging；只有 StudyFlow 的事务提交组件可以更新正式数据。
7. 如果技术实现与文档存在冲突，先指出冲突和最小修订建议，不要静默改变架构。
8. 按 Phase 1–4 分阶段实施，每阶段编译、验证并汇报，不要一次性堆叠所有功能。
9. 优先保证数据不丢失、协议可用、统计准确，再完善视觉细节。
10. 不做超出 v1.0 范围的功能。

### 0.2 交付目标

最终交付：
- 可构建、可运行的 StudyFlow macOS App。
- 完整 Xcode 项目和 Swift 源码。
- 初始化时可创建的 AI Workspace 目录结构及模板文件。
- README 和 AI 编辑规则。
- 数据协议、事务、恢复及测试实现。
- 构建与运行说明。
- 测试结果及尚未解决的问题。

---

# 1. 产品定义（PRD）

## 1.1 产品定位

StudyFlow 是一个本地优先的个人学习数据分析工具。用户通过豆包或其他具备本地文件访问能力的外部 AI，以自然语言记录学习活动。外部 AI 按文件协议生成数据提案，StudyFlow 负责验证、备份、提交、审计、统计和可视化。

StudyFlow 不集成 AI，不向外部服务发送学习数据，不需要用户账号或网络服务。

## 1.2 核心使用流程

1. 用户向外部 AI 描述学习活动。
2. AI 读取 Workspace 中的规则、正式数据和版本信息。
3. AI 生成完整 JSON 快照提案，写入 `inbox/proposals/`。
4. StudyFlow 发现提案并进行基础验证及版本检查。
5. 通过验证后，StudyFlow 先备份当前正式数据，再提交新快照。
6. StudyFlow 写入处理结果和审计记录。
7. StudyFlow 自动刷新图表。
8. AI 读取反馈文件并向用户报告成功或失败。

**提案写入成功不等于正式数据提交成功。只有反馈状态为 `ACCEPTED` 才表示正式提交完成。**

## 1.3 v1.0 功能范围

### 必须实现

- 今日、本周、本月和累计学习时间统计。
- 每日学习时长折线图。
- 科目时间分布环形图。
- 每周学习时长柱状图。
- 学习日历热力图。
- 学习记录只读列表、筛选和详情。
- 外部 JSON 文件变化监听和自动刷新。
- AI 完整快照提案协议。
- 基础 JSON / Schema / 版本校验。
- 每次正式提交前完整备份。
- 原子替换、事务日志和崩溃恢复。
- 审计日志、错误反馈和提案处理结果。
- 历史备份查看、差异比较和手动恢复。
- 安徽省公务员考试倒计时及可编辑考试日期。
- Workspace 初始化、目录授权和设置管理。
- 完整数据包导出。

### v1.0 不实现

- AI 对话或 AI API。
- 云端数据库、账号、网络同步。
- 学习计时器。
- 学习任务管理和提醒。
- 正确率、考试成绩分析。
- 社交、排行榜。
- 客户端直接编辑正式学习记录。
- 自动清理历史备份。
- 复杂风险评分和常规人工审批。

## 1.4 目标用户与场景

单用户、个人使用。主要场景是通过自然语言让外部 AI 维护学习记录，并在 Mac 上查看学习投入趋势。

---

# 2. 产品与技术决策（冻结基线）

| 项目 | 决定 |
|---|---|
| 平台 | macOS |
| CPU 架构 | Apple Silicon 优先，仅要求 Apple Silicon |
| 最低系统 | macOS 14，若实现发现 API 限制须说明 |
| 语言 | Swift |
| UI | SwiftUI |
| 图表 | Swift Charts |
| 数据存储 | JSON 文件 |
| AI 交互 | 本地文件协议 |
| 数据库 | 不使用 |
| 后端 | 不使用 |
| 网络服务 | 不使用 |
| 第一版目标 | 学习时间统计与省考倒计时 |
| 备份策略 | 每次正式提交前完整备份 |
| 备份保留 | 永久保留，用户手动清理 |
| 普通数据修改 | 自动验证、自动提交 |
| 恢复方式 | 应用内查看、比较并手动恢复 |

---

# 3. 系统架构（ARCHITECTURE）

## 3.1 逻辑架构

```text
External AI (Doubao / other AI)
          |
          | Read rules + official data
          | Write proposal
          | Read feedback
          v
AI Interaction Workspace
  - README.md
  - rules/
  - data/
  - inbox/proposals/
  - feedback/
          |
          | Local file protocol
          v
StudyFlow Core
  - Workspace Manager
  - File Monitor
  - Proposal Manager
  - Validation Engine
  - Transaction Manager
  - Backup Manager
  - Audit Manager
  - Recovery Manager
  - Analytics Engine
          |
          v
SwiftUI + Swift Charts
  - Overview
  - Trends
  - Subjects
  - Records
  - Settings
  - Data Integrity
```

## 3.2 数据隔离原则

必须区分三类数据：

- **Production：** 正式数据，图表和统计唯一允许读取的数据源。
- **Staging：** 外部 AI 提交的待处理提案。
- **Backup：** 每次正式提交前保存的正式数据完整快照。

规则：
1. 图表不得读取 Staging 或 Backup 作为当前统计数据。
2. 提案在提交前不能影响 Production。
3. 外部 AI 只能向 `inbox/proposals/` 写入新提案。
4. 外部 AI 只能读取规则、正式数据、版本信息和反馈。
5. 只有 StudyFlow Transaction Manager 可以替换 Production。
6. Backup、logs、transactions 由 StudyFlow 管理。
7. 文件夹划分是逻辑隔离，不自动等于操作系统权限隔离。若 AI 工具支持细粒度授权，应只授予 Workspace 读取权限和 proposals 目录写入权限；若无法做到，StudyFlow 必须检测正式数据、规则、备份和日志的非预期外部变化，并通过哈希、备份和恢复兜底。

## 3.3 建议项目代码模块

保持轻量，按职责分层，不做过度抽象：

- `Models/`：Codable 数据模型。
- `Workspace/`：目录初始化、授权、路径管理。
- `FileMonitoring/`：文件变化监听和稳定性检测。
- `Proposals/`：提案发现、去重、归档。
- `Validation/`：JSON、Schema、数据和版本验证。
- `Transactions/`：提交状态机、事务锁、崩溃恢复。
- `Backups/`：快照、清单、完整性检查。
- `Audit/`：审计与错误日志。
- `Analytics/`：统一统计计算。
- `Views/`：SwiftUI 页面。
- `App/`：应用入口、导航和依赖组装。

---

# 4. Workspace 目录结构

建议由 StudyFlow 首次启动时初始化：

```text
StudyFlow/
├── README.md
├── rules/
│   ├── AI_EDITING_RULES.md
│   ├── DATA_SCHEMA.md
│   └── CATEGORIES.json
├── data/
│   ├── study_records.json
│   ├── current_version.json
│   └── settings.json
├── inbox/
│   └── proposals/
├── feedback/
│   ├── latest_status.json
│   └── results/
└── system/
    ├── backups/
    │   └── backup_manifest.json
    ├── logs/
    │   ├── audit.jsonl
    │   └── errors.jsonl
    └── transactions/
        ├── journal.jsonl
        └── active_transaction.json
```

说明：
- `README.md` 是外部 AI 的入口说明。
- `rules/` 是 AI 编辑规则、Schema 和分类。
- `data/study_records.json` 是正式学习数据。
- `data/current_version.json` 是正式数据版本元信息。
- `data/settings.json` 保存应用配置，包含考试日期等。
- `inbox/proposals/` 是 AI 唯一需要写入的目录。
- `feedback/` 是 StudyFlow 写入、AI 读取的反馈区。
- `system/` 是内部数据安全区域，AI 不应修改。

应用首次初始化时创建模板文件，但不得覆盖用户已经存在的文件。若检测到目录中存在未知文件或已有数据，应先保留，不得清空。

---

# 5. 数据协议（DATA_SCHEMA）

## 5.1 正式学习数据格式

`data/study_records.json`：

```json
{
  "schema_version": 1,
  "records": [
    {
      "id": "UUID",
      "date": "2026-12-19",
      "subject": "行测",
      "category": "资料分析",
      "duration_minutes": 120,
      "content": "资料分析专项训练",
      "notes": "完成专项练习"
    }
  ]
}
```

字段规则：

| 字段 | 类型 | 规则 |
|---|---|---|
| schema_version | Integer | 当前为 1 |
| records | Array | 学习记录数组 |
| id | String | 每条记录唯一 ID，建议 UUID |
| date | String | `YYYY-MM-DD` |
| subject | String | 行测、申论、其他或未来扩展分类 |
| category | String | 对应科目下的分类 |
| duration_minutes | Integer | 必须大于 0 |
| content | String | 学习内容 |
| notes | String | 可为空 |

### 科目分类

**行测**
- 言语理解与表达
- 判断推理
- 资料分析
- 数量关系
- 常识判断

**申论**
- 归纳概括
- 综合分析
- 提出对策
- 应用文写作
- 大作文

**其他**
- 其他学习活动

未知分类不得导致有效记录被静默丢弃。若 Schema 版本不支持，应拒绝提交并给出明确错误。

## 5.2 版本文件

`data/current_version.json` 示例：

```json
{
  "data_version": 1,
  "schema_version": 1,
  "base_hash": "sha256-of-exact-production-file-bytes",
  "record_count": 0,
  "last_committed_at": null
}
```

- `data_version` 单调递增。
- `base_hash` 是正式 JSON 文件原始字节的 SHA-256。
- 版本文件由 StudyFlow 管理，AI 只读。
- 哈希计算必须使用文件原始字节，不得对解析后的对象随意序列化后计算。

## 5.3 应用设置文件

`data/settings.json` 示例：

```json
{
  "settings_schema_version": 1,
  "exam": {
    "name": "2027年安徽省公务员考试",
    "date": "2027-03-13",
    "date_status": "estimated",
    "date_source": "historical_estimate",
    "countdown_enabled": true
  },
  "preferences": {
    "appearance": "system",
    "week_start": "monday"
  }
}
```

2027-03-13 是临时估算日期，不是官方日期。设置界面允许用户修改日期并标记 `estimated` 或 `official`。外部 AI 的学习记录提案不得修改应用设置。

---

# 6. AI 文件交互协议（AI_PROTOCOL）

## 6.1 AI 工作规则

外部 AI 每次处理用户学习记录时：

1. 读取 `README.md`。
2. 读取 `rules/AI_EDITING_RULES.md`。
3. 读取 `rules/DATA_SCHEMA.md` 和 `rules/CATEGORIES.json`。
4. 读取 `data/study_records.json`。
5. 读取 `data/current_version.json`。
6. 根据最新正式数据生成完整快照。
7. 将快照写入 `inbox/proposals/` 下一个新的提案文件。
8. 检查对应 `feedback/results/{proposal_id}.result.json` 或 `feedback/latest_status.json`。
9. 只有收到 `ACCEPTED` 才能告诉用户更新成功。
10. 若为 `REJECTED` 或 `STALE`，读取错误说明，重新读取最新正式数据并生成新提案。

AI 不得修改正式数据、版本文件、反馈、备份、日志或事务文件。

## 6.2 Proposal 格式

每个提案是完整 JSON 快照，不是增量指令：

```json
{
  "proposal_schema_version": 1,
  "proposal_id": "UUID",
  "created_at": "2026-12-19T20:30:00+08:00",
  "base_version": 1,
  "base_hash": "sha256-from-current-version",
  "operation_description": "新增今日行测学习记录",
  "data": {
    "schema_version": 1,
    "records": [
      {
        "id": "UUID",
        "date": "2026-12-19",
        "subject": "行测",
        "category": "资料分析",
        "duration_minutes": 120,
        "content": "专项训练",
        "notes": ""
      }
    ]
  }
}
```

要求：
- `proposal_id` 唯一。
- `base_version` 和 `base_hash` 必须从当前版本文件读取并原样带入。
- `data` 必须是完整快照。
- `operation_description` 仅供展示，不能作为验证依据。
- StudyFlow 必须自行比较新旧记录 ID，识别新增、修改、删除。
- AI 不得声称提交成功；必须等待反馈。

## 6.3 提案文件写入

建议 AI 先写临时文件，再重命名为 `.json`。但不能假设所有 AI 工具都支持原子重命名，因此 StudyFlow 还必须：
- 只处理最终 `.json` 文件。
- 检查文件大小和修改时间是否稳定。
- 连续读取或延迟后再解析。
- 对解析失败的文件进行有限次数重试。
- 不得把临时文件当作正式提案。

## 6.4 Feedback 格式

成功反馈示例：

```json
{
  "proposal_id": "UUID",
  "status": "ACCEPTED",
  "transaction_id": "txn-uuid",
  "committed_version": 2,
  "records_added": 1,
  "records_modified": 0,
  "records_deleted": 0,
  "message": "学习记录已成功更新。",
  "updated_at": "2026-12-19T20:30:00+08:00"
}
```

失败反馈示例：

```json
{
  "proposal_id": "UUID",
  "status": "REJECTED",
  "error_code": "MISSING_REQUIRED_FIELD",
  "message": "记录缺少 duration_minutes",
  "details": {
    "record_id": "record-001",
    "field": "duration_minutes"
  },
  "action_required": "重新读取当前正式数据和编辑规则，修正提案后重新提交。",
  "updated_at": "2026-12-19T20:30:00+08:00"
}
```

状态：
- `PROCESSING`
- `ACCEPTED`
- `REJECTED`
- `STALE`
- `NEEDS_RECOVERY`

`latest_status.json` 是便捷状态摘要；每个提案的独立结果文件才是该提案的具体反馈。审计日志仍是 StudyFlow 内部操作记录。

## 6.5 重复提案和并发

- 已处理的 `proposal_id` 不得重复提交。
- 相同提案重复出现，应返回已有处理结果，不得再次创建备份或重复修改数据。
- 同一时间只允许一个正式提交事务。
- 多个提案可以排队，但每个提案提交前都必须重新检查 `base_version` 和 `base_hash`。
- 旧版本提案标记为 `STALE`，不自动合并，不自动覆盖。
- AI 需要重新读取最新正式数据并生成新快照。

---

# 7. 验证与提交策略（VALIDATION）

## 7.1 保持轻量，不增加繁琐审批

原则：基础校验通过且版本一致的提案自动提交。普通新增、修改和删除不要求用户确认。

必须检查：
1. JSON 是否可解析。
2. 必需字段和字段类型是否正确。
3. 日期格式是否正确。
4. `duration_minutes` 是否为正整数。
5. 记录 ID 是否唯一。
6. Schema 版本是否支持。
7. `base_version` 是否与当前版本一致。
8. `base_hash` 是否与当前正式文件一致。
9. 提案是否已经处理过。
10. 正式数据和备份是否可正常读取。

不做：
- 复杂风险评分。
- 学习数据真实性判断。
- 普通修改审批。
- 普通删除审批。
- 大量人为阈值拦截。

可以对明显结构错误、重复 ID、过期日期等给出提示，但不得用主观学习时长阈值频繁阻断用户。若确需异常提示，提示不等于自动判定数据虚假；是否阻断应由明确的硬性数据规则决定。

## 7.2 差异计算

StudyFlow 按记录 ID 比较：
- 新增记录：新快照存在、旧快照不存在。
- 修改记录：ID 相同但字段值不同。
- 删除记录：旧快照存在、新快照不存在。

差异摘要由 StudyFlow 计算，不信任 AI 自报的数量。

---

# 8. 文件事务与原子提交（TRANSACTION）

## 8.1 事务状态

- `DETECTED`
- `VALIDATING`
- `PREPARED`
- `COMMITTING`
- `COMMITTED`
- `REJECTED`
- `RECOVERY_REQUIRED`

普通提案不需要审批状态。

## 8.2 正式提交顺序

1. 获取应用内事务锁，确保单写入者。
2. 重新读取正式文件和版本文件。
3. 重新校验 `base_version` 与 `base_hash`。
4. 解析并验证完整提案。
5. 计算差异。
6. 检查磁盘空间和目标目录可写性。
7. 创建当前正式 JSON 的完整备份。
8. 校验备份字节数及 SHA-256。
9. 确保备份已完成必要的文件同步。
10. 写入并持久化 `PREPARED` 事务记录。
11. 在 `data/` 同一文件系统创建新 JSON 临时文件。
12. 写入临时文件，执行文件同步，再重新解析并校验哈希。
13. 在提交前再次确认正式文件哈希仍为 `old_hash`。
14. 使用适当的 POSIX 原子替换操作替换正式文件。
15. 同步父目录元数据（在平台支持的情况下）。
16. 追加审计事件。
17. 更新 `current_version.json`，版本号递增。
18. 将事务标记为 `COMMITTED`。
19. 写入提案结果反馈并归档提案。
20. 刷新正式数据和图表。

重要：
- 原子替换不等于多文件事务。
- 备份、正式 JSON、版本文件和日志不能假设可同时原子更新。
- 事务日志和哈希用于崩溃后判断提交进度。
- 备份失败时不得替换正式数据。
- 正式数据替换前任何提案均不得影响图表。
- 提交完成后图表只读取 Production。

## 8.3 事务日志

示例：

```json
{
  "transaction_id": "txn-uuid",
  "proposal_id": "proposal-uuid",
  "state": "PREPARED",
  "old_version": 1,
  "new_version": 2,
  "old_hash": "old-sha256",
  "new_hash": "new-sha256",
  "backup_path": "system/backups/backup_v001.json",
  "timestamp": "2026-12-19T20:30:00+08:00"
}
```

`journal.jsonl` 是事务恢复依据。审计日志是用户操作历史，错误日志用于诊断。三者用途不同。

## 8.4 崩溃恢复

启动时检查未完成事务：

- 当前正式文件哈希等于 `old_hash`：新数据尚未正式生效；保留备份和提案，安全放弃或等待重新处理。
- 当前正式文件哈希等于 `new_hash`：新数据已经替换；验证新数据，补齐审计、版本文件和反馈，完成事务。
- 当前正式文件哈希既不等于 `old_hash` 也不等于 `new_hash`：进入恢复模式，不自动覆盖正式文件。
- 若版本文件与正式文件不一致，使用事务日志和哈希判断，不盲目相信单一文件。
- 恢复过程必须幂等，重复启动不能重复提交、重复创建成功事件或重复递增版本。

不得在无法确认状态时自动选择备份覆盖正式数据。

---

# 9. 备份、审计与恢复（RECOVERY）

## 9.1 备份

每次正式提交前完整备份当前 Production。

命名示例：
- `backup_v000001.json`
- `backup_v000002.json`

规则：
- 永久保留。
- 不自动清理。
- 用户可以在应用内手动删除。
- 删除前显示影响并二次确认。
- 备份必须验证 SHA-256。
- 备份损坏时标记不可用，不覆盖或静默删除。
- 磁盘空间不足或备份失败时停止提交。
- 不允许为了完成提案而跳过备份。

建议 `backup_manifest.json` 记录：
- backup_version
- created_at
- source_data_version
- source_hash
- backup_hash
- record_count
- schema_version
- transaction_id
- file_name

## 9.2 审计日志

`audit.jsonl` 由 StudyFlow 单写入者追加。至少记录：
- event_id
- transaction_id
- proposal_id
- timestamp
- event_type
- previous_version
- current_version
- previous_hash
- current_hash
- records_added
- records_modified
- records_deleted
- backup_path
- result

事件类型包括：
- `PROPOSAL_DETECTED`
- `PROPOSAL_REJECTED`
- `DATA_COMMITTED`
- `RESTORE_COMMITTED`
- `RECOVERY_COMPLETED`

v1.0 不要求复杂哈希链。每条日志包含唯一 ID，并通过事务 ID 保证可关联和去重。日志尾部不完整时，保留原文件并安全隔离/修复尾部，不得静默丢弃历史日志。

## 9.3 错误日志

`errors.jsonl` 记录：
- error_id
- timestamp
- proposal_id（如适用）
- transaction_id（如适用）
- error_code
- message
- details
- recovery_action
- status

用户界面只显示简明的三类状态：
- 正常：更新成功。
- 待处理：文件仍在写入或等待重试。
- 异常：提案失败或数据需要恢复。

详细错误写入日志，用户可查看但不必日常处理。

## 9.4 手动恢复

恢复操作本身是一次新的正式事务：
1. 用户选择历史备份。
2. 验证备份哈希和 Schema。
3. 展示当前版本与目标版本的记录数量和逐条差异。
4. 用户确认恢复。
5. 先备份当前正式数据。
6. 将目标备份内容作为新版本提交。
7. 版本号继续递增，不回退。
8. 写入 `RESTORE_COMMITTED` 审计事件。
9. 刷新图表。

例如当前 v14 恢复 v11 内容，结果是新版本 v15，而不是把版本号改回 v11。

## 9.5 完整数据包导出

Settings 提供导出完整数据包：
- 正式数据。
- 当前版本信息。
- 规则文件。
- 备份及 manifest。
- 审计和错误日志。
- 事务日志。
- 应用设置。

导出到用户选择的位置。此操作用于防止整个本地目录或磁盘丢失。

---

# 10. macOS 文件访问与监控

## 10.1 目录授权

- 首次使用 `NSOpenPanel` 选择 Workspace。
- 使用 Security-Scoped Bookmarks 保存用户授权。
- 应用重启后恢复访问。
- 支持重新选择 Workspace。
- 授权失效时提示用户重新授权。
- 不把数据放在 App 沙盒容器内部作为共享目录。

## 10.2 文件监控

使用原生文件系统事件机制（例如 DispatchSource）监听 `inbox/proposals/` 和必要的数据目录。

要求：
- 处理外部原子重命名。
- 对事件进行 debounce。
- 检测文件稳定后再读取。
- 对相同文件内容或 proposal_id 去重。
- 同一时刻串行处理提案。
- 文件监听失效时尝试重建。
- 监听事件只表示文件可能变化，不代表文件已经写入完成。

`NSFileCoordinator` 只对遵循协调协议的参与者提供协调能力，不能假设外部 AI 一定使用它。必须保留哈希冲突检查和稳定性检测。

## 10.3 外部篡改检测

AI 工作区可能无法实现真正的 OS 级细粒度权限。StudyFlow 应在启动和运行中检查：
- 正式数据是否被外部修改。
- current_version 是否与正式数据哈希一致。
- 规则文件是否发生非预期变化。
- 备份和日志是否缺失或损坏。

如果正式数据被外部修改且无法通过事务日志解释：
- 暂停自动提交。
- 保留当前文件，不自动覆盖。
- 提示用户检查或恢复。
- 记录错误。

---

# 11. 统计规则（ANALYTICS）

所有页面必须调用同一套 Analytics Engine，禁止在不同页面重复实现统计口径。

1. **Daily Total：** 同一自然日所有记录的分钟数之和。
2. **Weekly Total：** 按本地日历周统计，周一为每周第一天。
3. **Monthly Total：** 按自然月统计。
4. **Subject Distribution：** 按 subject 汇总时长。
5. **Category Distribution：** 按 category 汇总时长。
6. **Average on Study Days：** 只计算有学习记录的日期。
7. **Calendar Daily Average：** 可另行提供包含零学习日期的日历平均值，必须明确标注口径。
8. **Study Streak：** 根据本地自然日是否存在有效学习记录计算连续学习天数。
9. **Total Study Time：** 所有有效记录的 duration_minutes 总和。

要求：
- 没有记录的日期在趋势图中显示为 0。
- 日期使用本地 Calendar 计算，不使用简单秒数除以 86400。
- 正确处理跨月、跨年和闰年。
- JSON 日期字符串按本地日期处理，避免 UTC 转换造成日期偏移。
- 统计时长统一先使用整数分钟，展示时再转换为小时。

---

# 12. UI 规格（UI_SPEC）

## 12.1 总体风格

- 现代、简洁、接近 Apple 原生应用。
- SwiftUI Sidebar + Detail 布局。
- 支持浅色、深色和系统外观。
- 使用系统语义颜色。
- 不做网页 Dashboard 风格。
- 避免过多卡片、阴影和装饰。
- 图表简洁、可读、交互明确。

## 12.2 页面

### Overview

首页顶部显示考试倒计时，其下显示：
- 今日学习时间。
- 本周学习时间。
- 本月学习时间。
- 累计学习时间。
- 最近 7 天学习折线图。
- 科目时间分布环形图。
- 最近学习记录。

### Trends

- 7 天、30 天、90 天趋势切换。
- 每日学习时间折线图。
- 每周学习时间柱状图。
- GitHub 风格学习热力图，默认最近 6 个月。
- 日均学习时间、学习天数、连续学习天数。

### Subjects

- 行测和申论时间分布。
- 行测五大模块时间分布。
- 申论题型时间分布。
- 科目最近 30 天趋势。

### Records

- 只读记录表格。
- 日期排序。
- 科目和分类筛选。
- 日期范围筛选。
- 记录详情。
- 不提供新增、修改、删除正式记录按钮。

### Settings

- Workspace 路径和授权状态。
- 打开 Workspace。
- 重新选择目录。
- 手动刷新。
- 数据最后成功读取时间。
- 考试日期设置。
- 备份列表与手动清理。
- 历史版本差异比较和恢复。
- 完整数据包导出。
- 应用外观设置。

### Data Integrity

可以作为 Settings 内的独立区域或子页面，显示：
- 正式数据状态。
- JSON / Schema 状态。
- 当前版本和哈希。
- 最近事务状态。
- 备份完整性。
- 未完成事务。
- 最近错误。
- 恢复入口。

## 12.3 考试倒计时

默认值：
- 名称：2027年安徽省公务员考试。
- 暂定日期：2027-03-13。
- 状态：`estimated`。
- 来源：历史日期模式估算，非官方公告。

日期可在 Settings 修改并标记：
- `estimated`
- `official`

显示规则：
- 未到考试日：显示剩余自然日。
- 考试当天：显示“今天考试”。
- 已过考试日：显示“考试已结束”。
- 未确认日期：显示“预计”标识。
- 倒计时可关闭。

不要把 2027-03-13 写死在业务逻辑中，必须从 settings.json 读取。

---

# 13. 测试计划（TEST_PLAN）

## 13.1 功能测试

- 首次初始化 Workspace。
- 正确加载 JSON。
- 外部文件更新后刷新。
- 每日、每周、每月统计。
- 图表筛选和日期范围。
- 考试倒计时修改。
- 记录筛选和排序。
- CSV 导出。
- 完整数据包导出。

## 13.2 协议测试

- 合法提案成功提交。
- 缺字段提案拒绝。
- 非法 JSON 拒绝。
- 重复 ID 拒绝。
- 重复 proposal_id 不重复提交。
- base_hash 不匹配时标记 STALE。
- base_version 不匹配时标记 STALE。
- 多提案串行处理。
- 失败反馈文件正确生成。
- AI 可根据反馈重新提交。

## 13.3 安全与故障测试

- 备份前模拟应用退出。
- 备份后、PREPARED 前模拟退出。
- PREPARED 后、替换前模拟退出。
- 正式文件替换后模拟退出。
- 审计写入后、版本文件更新前模拟退出。
- 磁盘空间不足。
- 备份损坏。
- 正式 JSON 被外部修改。
- 规则文件被外部修改。
- Workspace 授权失效。
- 提案文件写入中断。
- 临时文件残留。
- 日志尾部不完整。

## 13.4 核心验收标准

1. Staging 提案永远不能直接影响图表。
2. 无效提案不能改变正式数据。
3. 版本冲突不能覆盖新数据。
4. 每次正式数据变化之前必须有可验证的完整备份。
5. 应用崩溃后能够根据事务日志和哈希判断状态。
6. 无法确定状态时不得自动覆盖正式数据。
7. 已成功提交的提案不得重复提交。
8. 图表统计结果必须与正式 JSON 一致。
9. 恢复操作必须生成新的递增版本。
10. 普通用户记录学习不需要复杂审批。

---

# 14. 分阶段实施计划

## Phase 1：核心数据系统

实现：
- Xcode 项目基础。
- Workspace 初始化。
- JSON 数据模型。
- 版本文件。
- AI Workspace 模板和 README。
- Proposal 文件发现。
- 基础文件监听。
- 统计引擎。
- 考试倒计时设置和日期计算。

验收：
- 可以初始化 Workspace。
- 可以读取正式 JSON。
- 外部放入合法提案后能检测到。
- 统计结果正确。
- 修改考试日期后倒计时更新。

## Phase 2：数据安全系统

实现：
- Proposal Manager。
- Validation Engine。
- SHA-256 和版本冲突检查。
- 完整备份。
- Transaction Manager。
- 原子替换。
- Audit / Error logs。
- Feedback 文件。
- 崩溃恢复。

验收：
- 合法提案自动提交。
- 无效提案不影响 Production。
- 备份失败时不提交。
- 重复提案不重复提交。
- 模拟崩溃后能正确恢复。

## Phase 3：完整 macOS UI

实现：
- Sidebar 导航。
- Overview。
- Trends。
- Subjects。
- Records。
- Settings。
- Data Integrity。
- 备份历史、差异比较和恢复界面。

验收：
- 所有图表来自统一 Analytics Engine。
- UI 不读取 Staging 作为正式统计。
- 文件变化后 UI 自动更新。
- 错误状态清晰展示。

## Phase 4：集成测试与发布

实现：
- 完整故障注入测试。
- 豆包真实文件交互测试。
- 修复 UI 和数据边界问题。
- Release 构建。
- README 和用户操作指南。
- 导出完整数据包测试。

验收：
- 完成本文档测试计划中的核心用例。
- App 可正常启动、退出和重启。
- Workspace 授权持久有效。
- 无未解决的高优先级数据丢失问题。

---

# 15. 未纳入 v1.0 的后续方向

以下仅作为未来可能扩展，不得在 v1.0 擅自实现：
- 正确率和考试成绩。
- 学习计划和完成率。
- 多个考试目标。
- 更多学习科目。
- 数据导入和迁移工具。
- 跨设备同步。
- 更丰富的学习效率分析。

---

# 16. 最终工程约束

1. 优先最小增量实现，复用已有代码。
2. 不做无必要的架构重构。
3. 不引入不必要的依赖。
4. 不创建重复或没有实际用途的文档。
5. 不为了代码规模增加抽象层。
6. 数据安全机制必须有真实测试，不接受只实现界面或模拟状态。
7. 不得让 AI 提案直接覆盖正式数据。
8. 不得跳过备份。
9. 不得在版本冲突时自动覆盖。
10. 对无法确认安全性的恢复场景，停止自动操作并保留现场。
11. 每个 Phase 完成后编译、测试并汇报。
12. 最终报告说明已实现功能、测试结果、文件位置和遗留问题。

**最终产品原则：数据安全必须可靠，但日常使用必须简单。用户只需要向外部 AI 描述学习情况；正常情况下，StudyFlow 自动完成验证、备份、提交、反馈和图表刷新。**
