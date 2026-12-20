# StudyFlow 1.0 · 本机候选版

StudyFlow 是一款本地优先的个人学习记录与统计应用，支持学习趋势、考试倒计时、外部 AI 提案、自动备份与恢复。

面向 Apple Silicon 和 macOS 14 及以上系统。技术基线为 [技术规格 v1.2](docs/specs/StudyFlow_Technical_Specification_v1.2.md) 和 [UI 规格 v1.1](docs/specs/StudyFlow_UI_Design_Specification_v1.1.md)。

[用户操作指南](docs/USER_GUIDE.md) · [测试报告](docs/RELEASE_REPORT.md) · [历版开发与设计规格](docs/specs)

个人使用时，请将学习工作目录和导出包保存在仓库外。构建产物留在本机，可用下方命令重新生成。

## 下载安装

[下载 StudyFlow 1.0 DMG](https://github.com/HITgyh/StudyFlow/raw/refs/heads/main/installers/StudyFlow-1.0-macOS-arm64.dmg) · [SHA-256 校验值](installers/StudyFlow-1.0-macOS-arm64.dmg.sha256)

适用于 Apple Silicon 和 macOS 14 及以上。打开 DMG，将 StudyFlow.app 拖入 Applications，复制完成后推出磁盘映像，再从「应用程序」启动。此个人版使用临时签名，未经 Apple 公证，从网络下载后 macOS 可能会阻止打开。

重新打包时，先运行 `bash check.sh --release`，再运行 `bash package-dmg.sh`。脚本会挂载并验证映像，在 installers 目录生成 DMG 和校验文件。

## 构建和测试

用 Xcode 打开 StudyFlow.xcodeproj，选择 StudyFlow 并运行。也可以使用 Command Line Tools 在仓库根目录执行以下命令。

```sh
bash check.sh
open .build/StudyFlow.app
```

脚本运行 Tests/StudyFlowTests 下的独立 Swift 测试，随后构建本地开发应用并做临时签名。测试只操作独立临时目录。若工具链同时提供两份仅注释不同的 SwiftBridging 模块定义，脚本使用 .build 内的编译器文件映射消除重复定义，不修改系统文件。

## 试用

1. 选择一个新建的空文件夹。应用生成空记录、版本、考试设置、规则及工作目录结构。不要选择源码仓库。已有工作目录会按版本和原始文件哈希校验，读取失败请保留现场。
2. 在「考试设置」修改日期。预设 2027-03-13 为估算日期。保存前在 data 目录保留独立的设置副本。修改不会递增学习数据版本。
3. 第一阶段目录仍保留原 README。先核对 inbox/proposals 下的积压文件，再选择「升级第一阶段模板」。应用只升级可识别的模板，原件保存到 system/recovery。自定义或不匹配的规则会暂停提交。
4. 外部工具先读工作目录内的 README.md 和 rules 下的文件。按协议 2 在 inbox/proposals 下新建完整快照，推荐使用新 UUID，先写 .tmp，再改名为 .json。应用启动和刷新时会补扫目录，普通有效增删改会自动提交。目录内的正式文件、版本、规则、反馈和系统文件均由应用维护。
5. 以 feedback/results/{proposal_id}.result.json 的匹配结果为准。只有 ACCEPTED 表示成功。REJECTED 和 STALE 需按反馈基于最新数据重新生成提案，使用新 ID。没有结果时请等待。出现 NEEDS_RECOVERY 时停止重试，保留工作目录检查。latest_status.json 只作状态摘要。

## 安全机制

- [Proposals.swift](Sources/StudyFlow/Proposals.swift) 校验提案、日期和变更范围，核对历史反馈并归档。快照不得包含设置。相同 ID 不得重复提交。
- [Transactions.swift](Sources/StudyFlow/Transactions.swift) 在目录锁内复核基线，创建并回读完整备份，同目录同步候选文件后原子替换。重启按日志与哈希判断进度，无法确认时保留现场。目录锁约束遵循协议的写入者，无法禁止其他进程直接修改文件。
- [Recovery.swift](Sources/StudyFlow/Recovery.swift) 提供恢复预览、确认后重新校验、备份删除与中断续办。恢复会先备份当前数据，再以更高版本提交。备份无自动清理。
- [Exchange.swift](Sources/StudyFlow/Exchange.swift) 提供 CSV、诊断、完整目录包和独立重建。完整包包含敏感历史，建议另存到独立存储。保留原包并复制到新位置后再打开副本。应用首次打开会验证清单，成功后将清单移入历史区。未决提案留在 system/export_pending 下，不自动重放。
- [TransactionTests.swift](Tests/StudyFlowTests/TransactionTests.swift) 使用真实临时目录、子进程退出、并发读写和故障注入检验事务。磁盘容量不足通过注入可用空间模拟。

## 使用界面

首次运行按六步引导选择外观、考试和工作目录。新目录使用引导草稿，已有目录优先保留原设置。使用外部 AI 前请检查其文件权限和隐私设置。StudyFlow 不会主动上传学习数据。

- ⌘1–4 打开总览、趋势、科目和记录。趋势页可按 7、30、90 天逐期回看，点「今天」回到当前周期。周柱和热力图始终截至今天。选中图表日期或模块可查看对应记录，用 ⌘[ 和 ⌘] 后退、前进。
- ⌘F 查找记录，⌘I 切换记录详情，⇧⌘C 复制记录 ID，⌘E 导出。记录页仅供查询与复制。右键可按同科目、同分类或当天筛选，复制记录时包含整数分钟和原始 ID。筛选结果和 CSV 基于同一版本。
- ⌘, 打开独立设置窗口。备份与恢复页可核验备份、比较、恢复、二次确认删除及检查受损目录。若无法确认正式数据，保留现场并重建到独立目录，再手动切换。
- 默认关窗后继续后台监听。菜单栏左击打开概览，右击打开快捷操作。⌘Q 完全退出。登录启动与通知默认关闭，启用取决于系统授权。

## 界面测试

完成 `bash check.sh` 后，可在已登录图形桌面的 Mac 上运行以下命令。测试构建使用独立的应用标识和临时目录，会短暂显示测试窗口。截图仅包含测试数据，保存在 .build/screens。

```sh
bash Tests/Interface/build.sh
.build/StudyFlowUITests.app/Contents/MacOS/StudyFlow
```

自动检查覆盖引导、三档窗口、视图与排序、历史周期、复制字段、版本比较、日志、关窗后真实提案提交、过期拒绝、书签重开和损坏重检。登录与 Dock 组合按策略测试，未实际注销系统。系统登录、通知授权、VoiceOver、睡眠唤醒和签名发布仍需单独验收。

## 第四阶段验证与打包

参阅[操作指南](docs/USER_GUIDE.md)与[集成测试报告](docs/RELEASE_REPORT.md)。在仓库根目录依次运行以下命令。

```sh
bash check.sh
bash Tests/Interface/build.sh
bash Tests/Interface/run.sh
bash Tests/Integration/external.sh
bash Tests/Integration/bench.sh
bash check.sh --release
(cd dist && shasum -a 256 -c StudyFlow-1.0-macOS-arm64.zip.sha256)
```

界面测试需要已登录的图形桌面。外部协议测试使用 Python 3 和本机 Swift 监听器，空闲 60 秒后自动写入合成提案。若要与豆包联调，单独运行 `bash Tests/Integration/external.sh --manual`，仅给豆包授权 READY 后打印的临时目录，按操作指南试记一次，监听等待 15 分钟。脚本不自动向任何服务发送内容。

Release 脚本先执行核心测试，再以 -O 构建独立应用，临时签名，验证架构、解压后的签名与可执行文件，并在 dist 生成 ZIP 和 SHA-256 文件。仅供本机验收，未使用 Developer ID，未公证或上传。
