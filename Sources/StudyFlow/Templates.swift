import Foundation

enum Templates {
    static let readme = """
    # StudyFlow · 提案协议 2
    先读 rules/AI_EDITING_RULES.md、DATA_SCHEMA.md 和 CATEGORIES.json。
    仅在 inbox/proposals/ 新建完整快照提案。只以匹配本次 ID 的 ACCEPTED 反馈确认提交成功。
    """
    static let detectionOnly = readme.replacingOccurrences(
        of: "只以匹配本次 ID 的 ACCEPTED 反馈确认提交成功。", with: "当前开发版只检测，不提交，不产生成功反馈。")
    static let rules = """
## 6.1 AI 工作规则

外部 AI 每次处理用户学习记录时：

1. 读取 `README.md`。
2. 读取 `rules/AI_EDITING_RULES.md`。
3. 读取 `rules/DATA_SCHEMA.md` 和 `rules/CATEGORIES.json`。
4. 读取 data/current_version.json 为 A，完整读取 data/study_records.json 的原始字节，再读取版本文件为 B。
5. 确认 A、B 的版本号、Schema 与哈希相同，所读原始字节 SHA-256 与 A.base_hash 相等，解析后的条数匹配，且读取期间未切换目录。冲突时丢弃整组读取再试，持续失败停止并报告。仅双读不能证明数据与版本匹配。无法读取完整字节或计算摘要的工具应停止自动写入，说明兼容性限制，不得声称验证成功。
6. 基于验证过的内容，先从用户请求确定变更 ID 集合，再生成完整快照。不得从最终快照反推声明来掩盖遗漏。
7. 将快照写入 `inbox/proposals/` 下一个新的提案文件。
8. 读取对应 `feedback/results/{proposal_id}.result.json`。摘要只用于发现状态，不能把其他提案的成功当作本次结果。
9. 只有收到 `ACCEPTED` 才能告诉用户更新成功。
10. 若为 `REJECTED` 或 `STALE`，读取错误说明，重新读取最新正式数据并生成新提案。

AI 不得修改正式数据、版本文件、反馈、备份、日志或事务文件。
使用新 UUID，先写 .tmp 再改名为 .json。未收到匹配结果时说明待处理。
NEEDS_RECOVERY 时停止重试。不要新增未来学习日期，不要把已有记录改到未来。
"""
    static let schema = """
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

未知科目、未知分类在结构合法时保留原始字段和 ID，纳入统计与筛选，按 (subject, category) 分组，不改写为「其他」。新类别不自动修改规则文件。若 Schema 版本不支持，应拒绝提交并给出明确错误。
## 6.2 Proposal 格式

每个提案是完整 JSON 快照，不是增量指令：

```json
{
  "proposal_schema_version": 2,
  "proposal_id": "UUID",
  "created_at": "2026-12-19T20:30:00+08:00",
  "base_version": 1,
  "base_hash": "sha256-from-current-version",
  "change_scope": {
    "added_ids": ["record-001"],
    "modified_ids": [],
    "deleted_ids": []
  },
  "operation_description": "新增今日行测学习记录",
  "data": {
    "schema_version": 1,
    "records": [
      {
        "id": "record-001",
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

### 6.2.1 变更范围与升级

change_scope 三个数组均必填，空集合写 []。ID 为非空字符串，各组内唯一且组间互斥。应用在锁内对可信旧快照和候选快照独立计算第 7.2 节三组 ID，忽略数组顺序，逐集合精确相等才通过。纯排序不算编辑。修改必须沿用原 ID。漏报、多报、错组或缺字段返回 REJECTED / CHANGE_SCOPE_MISMATCH，提供差异类别与数量，不进入备份或替换。声明降低意外截断风险，无法证明真实意图。正常增删改仍自动提交，无数量阈值。
"""
    static let categories = [
        "行测": ["言语理解与表达", "判断推理", "资料分析", "数量关系", "常识判断"],
        "申论": ["归纳概括", "综合分析", "提出对策", "应用文写作", "大作文"],
        "其他": ["其他学习活动"]
    ]
    static let settings = """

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
    "week_start": "monday",
    "theme": "vital_green",
    "custom_theme_hex": null,
    "subject_colors": {},
    "average_mode": "study_days",
    "show_average_line": false,
    "records_view": "grouped"
  }
}
"""
}
