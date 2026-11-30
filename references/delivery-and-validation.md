# 题包交付与验证证据

完整文件交付、真实实测归档或修订本技能时读取本文件。按用户实际范围选用模板；局部修改 Rubrics 不需要重建全部题包。平台字段和门槛从 [submission-rules.md](submission-rules.md) 读取，来源和历史确认范围从 [source-index.md](source-index.md) 读取。

## 1. 作者侧项目上下文

先复用现有对话与文件中已给的信息，再把影响规则选择的事实记入该任务的作者侧记录。记录用于避免跨项目误用历史事实，不需要为填写模板打断本地工作。

| 字段 | 填写方式 |
| --- | --- |
| 用途与工作模式 | 练习/原型/指定项目提交；设计/组装/局部优化/审查/返修 |
| 项目与批次 | 名称、平台 ID、批次或领取记录；没有就写未提供，不编造 ID |
| 适用来源 | brief/表单/任务说明的文件或 URL、版本、章节；明确是文档版本还是在线状态 |
| 来源包与信息时点 | bundle ID、版本、信息截止日、规则适用时点、必要时区 |
| 材料模式与联网 | 真实/公开冻结/模拟/混合；研究联网与答题联网分开 |
| 用户确认逐项记录 | 确认事项、明确值、日期、项目/批次范围、原消息锚点或导出；有导出才记哈希 |
| 证据状态 | 当前明确确认/沿用历史确认摘要/按文档核对/在线已核验/未核验，不合并成一个“已确认” |
| 继承与更新 | 为什么属于同一范围；项目切换、批次变化、有效 brief 更新或页面冲突时重核哪些项 |
| 交付与授权范围 | 本地文件、实测或平台操作是否在用户请求范围；已存在的授权直接复用 |

同范围的明确确认不反复追问。只按某版本文档审查时，可以给出“按该版本”的完整结论，不要求先取得今天的在线页面。新项目、新批次不能继承 C1 中的动态值；仅同名不证明范围一致。若只有历史摘要，保留事实和证据限制，不杜撰原消息或把本次修订请求当作重新确认。

## 2. 完整题包的组织

多轮审查、实测或返修任务默认采用单主干工作区结构：保留 `task-package/` 作为唯一当前交付与校验根目录，把版本总览（`VERSION`、`CHANGELOG.md`）、不可变历史快照（`versions/v1.0/`、`versions/v1.1/`）、跨版本统一实测归档（`runs/v<实际被测版本>-r<两位轮次>-<模型标识>/`）和外部校验报告（`reports/`）放在 `task-package/` 外部，防止多版本混入上传槽位或快照重复拷贝实测大附件。完整版本语义、冻结流程与旧 `backups/` 迁移规则见 [version-management.md](version-management.md)。

```text
<task-workspace>/
  VERSION
  CHANGELOG.md
  task-package/
    manifest.csv
    input/
      prompt.md
      attachments/
    answer/
      ideal-steps.md
      golden-response.md
      rubrics.md
      attachments/
    submission/
      prompt-attachment-necessity.md
      golden-response-attachments.md
      golden-attachment-necessity.md
      doubao-response-evaluation.md
      network-required.md
      network-time-limit.md
    author/
      project-context.md
      source-register.csv
      evidence-map.csv
      difficulty-ledger.md
      qa-record.md
  versions/
    v1.0/
    v1.1/
  runs/
    v1.1-r01-doubao-2.1pro/
      run-record.md
      raw-output.md
      attachments/
      evaluation.md
      painpoint-map.md
  reports/
```

一次性练习或单次便携导出仍兼容单包布局（`<task-id>/` 内含 `manifest.csv`、`input/`、`answer/`、`submission/`、`author/` 及可选 `runs/`、`VERSION`、`CHANGELOG.md`）；进入第二版迭代后统一升级为上述工作区结构。禁止在 `task-package/` 内混入 `versions/`、`backups/` 或旧版副本，禁止使用 `backups/task-package-v1.0-pre-audit` 替代 `versions/v1.0/`。

公开来源的快照和检索记录沿用 source-bundle 结构，不为配合目录复制多套来源。将模型应该看到的必要快照放到输入；作者侧检索日志和答案性证据图留在作者侧。无该类材料时可省略相关文件，不制造空文件冒充完成。

完整题包按 [submission-fields.md](submission-fields.md) 和 `assets/submission/field-map.json` 逐栏准备最终提交稿五栏字段。核心内容由 `input/` 和 `answer/` 中的文件承载；六个 `submission/` 文件承载独立补充说明（含第四栏的难度选择、回答评级与回答评价），不能替代核心交付文件；`author/` 记录专家/Skill 上下文、来源与难点台账，`runs/<run-id>/` 归档豆包原始输出、附件及分享/反馈链接作为评价依据，二者均不混入最终提交稿五栏。没有长附件或无需联网时写不适用及原因，没有豆包真实运行时评价文件标待实测。理想回复附件索引对应 `answer/attachments/` 中的真实标准文件；清单或索引不能代替题面要求的交付物。补交字段时复用已有题包，只更新受影响文件与清单。`submission/` 清单行用 `audience=metadata`、`platform_slot=none`，平台按各字段分别填写。

清单每行至少记录：`relative_path`、`version`、`purpose`、`audience`、`platform_slot`、`exists`、`open_check`、`content_check`、`evidence_location`。在版本化工作区中，`version` 列统一对齐当前整体版本号（与工作区 `VERSION` 的 `current_version` 一致），并建议补充可选列 `last_changed_version`（记录单文件最近实质改动版本）和 `sha256`（文件内容 64 位小写哈希），由 `scripts/manage-task-version.ps1` 自动更新、由 `scripts/validate-task-package.ps1` 自动校验；哈希一致不证明内容正确。输入附件每个都要实际存在、可打开，不能只列文件名。首轮盲测仅导出输入目录，清单不得把隐藏答案带入。

推荐机器字段值：`audience` 为 `input/answer/author/run`，对应目录为 `input/answer/author/runs`，`platform_slot` 分别为 `prompt/golden_response/none/model_output`；根目录清单/交付说明使用 `metadata/none`。在本地 `manifest.csv` 中，`answer/` 目录下的全部答案与评分侧文件（含 `ideal-steps.md`、`golden-response.md`、`rubrics.md` 及 `answer/attachments/`）统一填写 `audience=answer`、`platform_slot=golden_response`，以保持目录角色与本地校验脚本一致；平台实际提交时再分别上传至对应栏目。无解或不批准情景不得在缺少状态列的执行计划附件（如 `plan.csv`）中伪造已放行或无状态区分的分配行；本地包校验报告写入题包目录之外，不留存在 `<task-id>/` 内部。`exists` 填 `true`；`open_check` 用 `readable/previewed`，`content_check` 用 `verified/pending/not_applicable`；`evidence_location` 指向实际核验记录或清楚描述待复核项。这些是本地约定，不是平台字段。检查脚本默认接受等价状态描述，未识别措辞列为人工复核；使用 `-StrictManifestValues` 才严格比对约定值。不能因旧包采用其他完整清单措辞就判业务失败。

需要文档、表格、幻灯片或 PDF 时，使用环境可用的相应制作/渲染技能并查看关键页面。带表头的 CSV 与 Markdown 题包可直接解析检查；若输入流属于无表头原始 CSV（例如行情逐笔消息流），允许使用无表头逐行字段数一致性解析并在清单或人工复核栏标明其列定义与字段说明所在位置，不应仅仅因为首行无唯一表头就误判为文件损坏。二进制文件仅能读到字节不算视觉检查通过。不得为了使用脚本改掉用户要求的交付格式。

## 3. 本地交付完成条件

针对本次要求逐项复核，未做的写待补或不适用：

1. 任务对象、输入范围、交付物和使用者明确；必须的规则、对象键、单位、时点齐全。
2. 实际生成约定的文件格式并打开检查；必要时预览表格/文档/PDF，核对关键内容和可读性。
3. 仅用题面与允许输入独立复算 GT；保留关键计算、证据与对账位置。生成者的自查与领域专家复核分别记录。
4. Prompt、输入、Ideal Steps、GT、答案附件与 Rubrics 的对象、数字、日期、单位、状态一致；每个关键结论和难点可追溯。
5. Rubric 前五字段逐条填写；数值字段条件必填；替代边界按需；Gate 每条填写。检查具体内容，不能只数标题。
6. 输入不存在答案性结论、排除清单、校验值或作者台账；真实数据脱敏，模拟/现实来源说明准确。
7. 平台需要但尚无证据的运行、上传或分类项单列，不让外部待补项覆盖本地已完成结果。
8. 完整题包按最终提交稿五栏映射逐项核对；六个独立补充字段文件已生成并列入 manifest。理想回复附件索引对应真实文件，两份长附件说明各自适用，联网字段与题面一致，难度选择、回答评级与回答评价据 `runs/<run-id>/` 真实取证填写或标待实测/待确认。

局部优化只核验受影响条目和它们的依据、GT、一致性映射；不要为了套完整模板增加题面未要求的对象或交付物。

## 4. 状态与证据分开记录

“本地草稿/本地已核验/待模型实测/待平台核验”可以同时用于不同部分，用逐项状态表表达：

| 验证层级 | 可以据以填写的证据 | 不足以替代的事项 |
| --- | --- | --- |
| 文件存在与可打开 | 真实路径、打开/预览结果、版本 | 不能证明关键内容齐全或答案正确 |
| 本地内容核验 | 独立计算、来源映射、跨文件对账、Rubric 覆盖记录 | 不能证明领域专家已复核或平台已合格 |
| 模型行为验证 | skill 版本、输入、运行配置、完整原始输出与逐项评价 | 人工走查和结构检查不能替代真实运行 |
| 指定模型实测 | 项目要求的模型/环境/推理配置、回答和反馈链接、原始输出及附件 | 其他模型回归不能代替指定模型证据 |
| 平台核验 | 真实上传/字段/质检记录、平台分数和调用步数 | 本地分数、工具次数、时长不能代替平台统计 |

记录每项的状态、验证方式、证据位置、验证者和日期。没有发生的操作写未执行；已有证据据实引用，不生成示意链接、假日志或假统计。

真实运行记录归档在规范命名的 `runs/v<实际被测版本>-r<两位轮次>-<模型标识>/run-record.md`（模板见 `assets/versioning/run-record.md`），至少包括 `tested_package_version`、`tested_input_version`、`tested_input_sha256`、`evaluated_scoring_version`、`blind_isolation`、输入清单、模型和配置、运行日期/时区、原始输出路径、实际附件、回答/反馈链接（如适用）、计时来源、平台分数/步数来源、评级依据与 `legacy_folder_name`（若有旧名迁移）。盲测后再提供 GT 和 Rubrics 评分；新版本另开未接触答案的对话。创建新实跑前优先运行 `scripts/manage-task-version.ps1 -Action new-run` 自动锁定版本号与输入指纹；收到用户已有实跑目录时先按 `input_sha256` 反查实际被测版本，防止目录名与真实输入错位。

完整题包用 `scripts/validate-task-package.ps1 -RequireSubmissionFields` 检查 manifest、实际文件、六个独立补充字段、答案附件映射、输入隔离、单主干卫生（`P09`）与清单版本哈希（`P10`）；工作区存在 `VERSION` 或启用 `-RequireVersionControl`（可配合 `-WorkspaceRoot`）时，自动追加工作区版本同步（`P11`）及实跑目录命名、输入指纹与豆包评价时效校验（`P12`），详见 [version-management.md](version-management.md) 与 [validation-playbook.md](validation-playbook.md)。局部文件检查可省略提交字段开关；已有 submission 目录或非空字段映射列时自动检查六个补充字段。该脚本不验证其他平台栏目是否填写正确或模型运行/链接是否真实；文件检查通过后仍需逐栏内容复核、独立复算、语义泄露检查与专业判点评审。

## 5. 修订 skill 的验证

先在技能扫描目录之外保留原版、文件哈希和变更说明。对审查发现修订规则及所有同义入口，不把历史报告改写为当时已经修复。

运行轻量静态检查：

```powershell
$ErrorActionPreference = 'Stop'
pwsh -File <skill绝对路径>/scripts/validate-skill.ps1 -ReportPath <外部验证记录绝对路径>.json
```

脚本检查引用目标、UTF-8、围栏、入口基本字段、Rubric 定义/模板同步和回归用例文件。它不是完整 YAML schema 验证，也不计算专业正确率。脚本非零退出时读取报告定位问题，修复后复跑受影响检查。

按 [validation-playbook.md](validation-playbook.md) 和 `evals/coverage.json` 选择受影响用例，用同一 prompt 与输入对比新旧版本。每个 case 使用新上下文，执行者不读取评分期望或 oracle；已有题包审查直接查已有材料，局部优化不扩题，项目规则前置加载，加分项说明按类型判断，完整题包实际生成文件。保留实际输出与逐条证据，确定性项可脚本核对，专业质量仍需评审。用例扩充和单次通过不证明稳定产题率或触发准确率。

`evals/files/` 是测试夹具，其中候选 GT 和 Rubrics 故意含有待发现的错误，只供对应审查用例使用，不能抄作正确案例或正式标准答案。日常出题按模式加载业务参考，不默认加载回归答案或评分预期。

需要验证完整产题能力时，另选证据齐全的真实工作单元完成本地题包、领域专家独立复核、首轮盲测、Rubric 校准和适用平台验证。练习回归中的合成材料只用于技能测试，不作为真实业务原件或项目提交题。验证结论报告已完成层级与仍缺证据，避免把规则存在写成模型实测通过。
