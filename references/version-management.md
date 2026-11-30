# 题目版本管理与实测对齐规范

当题目进入多轮审查、跨平台核对、难度迭代、豆包实测或平台返修阶段时，读取本文件。本规范解决单主干交付契约下的历史归档混乱、版本总览缺失，以及实跑目录命名与真实被测输入版本错位的问题。配合 [delivery-and-validation.md](delivery-and-validation.md)、[difficulty-design.md](difficulty-design.md)、[submission-fields.md](submission-fields.md) 与 [quality-audit.md](quality-audit.md) 使用。

## 1. 单主干交付与工作区四区隔离

保留 `task-package/` 作为唯一当前交付与校验主干，防止多版本文件混入导致上传错槽位或校验报错；同时将版本总览、历史只读快照、跨版本实测归档和校验报告统一放在工作区根目录，形成清晰的四区隔离：

```text
<task-workspace>/
  VERSION                            # 当前版本总览卡片（人机共读，唯一状态入口）
  CHANGELOG.md                       # 版本演进总表、实跑与版本对齐表、分版本变更明细
  task-package/                      # 唯一当前交付主干（validate-task-package.ps1 与平台上传唯一取材目录）
    manifest.csv                     # 当前版清单（version 对齐当前版，可选 last_changed_version 与 sha256）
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
  versions/                          # 不可变历史快照（严禁编辑，严禁直接用于上传最新稿）
    v1.0/
      version-meta.json              # 冻结时间、冻结原因、变更范围、input_sha256、文件哈希表
      manifest.csv
      input/
      answer/
      submission/
      author/
    v1.1/
    v1.2/
  runs/                              # 跨版本统一实测归档（按实际被测版本与轮次命名，避免随快照重复拷贝）
    v1.1-r01-doubao-2.1pro/
      run-record.md
      raw-output.md
      attachments/
      evaluation.md
      painpoint-map.md               # 提难归因时按需生成
    v1.2-r01-doubao-2.1pro/
  reports/                           # 外部校验报告（validate-task-package.ps1 输出，不放入 task-package/）
```

### 目录红线与兼容模式

- **严禁混版进主干**：`task-package/` 内部严禁出现 `versions/`、`backups/` 或旧版副本文件（例如 `rubrics-v1.0.md`、`golden-response-old.md`）。
- **严禁以触发原因拼接备份目录名**：历史快照必须使用清晰的 `versions/v1.0/`、`versions/v1.1/`、`versions/v1.2/`，禁止使用 `backups/task-package-v1.0-pre-audit`、`backups/task-package-v1.1-pre-crossplatform` 等非规范目录名；冻结触发节点（如 `pre-audit`、`pre-crossplatform`）写入 `version-meta.json` 与 `CHANGELOG.md`。
- **单包兼容模式**：一次性练习或单次便携导出仍允许直接交付单个 `<task-id>/`（内含 `manifest.csv`、`input/`、`answer/`、`submission/`、`author/` 及可选 `runs/`、`VERSION`、`CHANGELOG.md`）。一旦题目产生第二版或需要归档实测，应升级为上述工作区结构。

## 2. 三层版本标识与升级判定规则

版本号采用 `v<主版本>.<次版本>`（如 `v1.0`、`v1.1`、`v1.2`、`v2.0`；仅做极小文字更正时允许三位 `v1.2.1`，默认采用两位）。工作区根目录 [VERSION 模板](../assets/versioning/VERSION) 同时维护三层版本标识：

1. `current_version`：`task-package/` 当前整体发布版本，与 `task-package/manifest.csv` 的 `version` 列保持一致。
2. `input_version` 与 `input_sha256`：最近一次改动 `task-package/input/`（含 `prompt.md` 与全部 `input/attachments/`）的版本号，以及按相对路径排序计算的目录级 SHA-256 指纹。只要 `input/` 未发生字节级变动，二者保持不变。
3. `scoring_version`：最近一次改动答案与评分侧（`task-package/answer/` 下全部文件）的版本号。

### 变更范围（`change_scope`）与实测效力矩阵

| `change_scope` | 变动范围 | 版本递增 | `input_version` | `scoring_version` | 对已有盲测的影响 |
| --- | --- | --- | --- | --- | --- |
| `input` | 仅改 `input/`（罕见，通常须联动答案） | 次版本 +1 | 升至新版本 | 不变 | 旧盲测对新版输入失效，须开新对话重跑盲测 |
| `input+scoring` | 同改 `input/` 与 `answer/`（常见修题与加难） | 次版本 +1 | 升至新版本 | 升至新版本 | 旧盲测对新版输入失效，须开新对话重跑盲测 |
| `scoring` | 仅改 `answer/`（修 GT、收紧 Rubric 边界），`input/` 零变动 | 次版本 +1 | 保持不变 | 升至新版本 | 既有同 `input_sha256` 干净原始输出可做新口径复评（保留原 `evaluation.md`，新增 `evaluation-on-v<X.Y>.md`）；严禁将复评分差说成题目加难 |
| `submission` | 仅补填 `submission/`、`author/` 或 `manifest.csv` 元数据 | 次版本 +1 或同版补录（须记入 `CHANGELOG.md`） | 保持不变 | 保持不变 | 既有实测继续有效 |
| `major` | 更换业务场景/主数据源、静态报告重构为交互仿真环境、平台返修大改 | 主版本 +1（如 `v2.0`） | 升至新版本 | 升至新版本 | 全部旧实测仅留作历史对比，新主版本须全新盲测 |

## 3. 冻结优先原则与旧 `backups/` 迁移

### 修改前冻结与实跑前冻结

1. **改前先冻**：对已审计、已冻结或已实跑的 `vX.Y` 做修改前，先将完好的 `task-package/` 冻结到 `versions/vX.Y/`，再把 `task-package/` 升级至下一版本（`vX.(Y+1)` 或 `v(X+1).0`）。已冻结快照只读，不得回写。
2. **跑前先冻**：每次准备将 `task-package/input/` 送入豆包或其他模型做干净盲测前，先执行冻结（使 `VERSION` 中 `lifecycle_state: frozen`），确保该次实跑所测输入永久可回溯，即使主干后续继续迭代也能通过 `versions/vX.Y/input/` 复核指纹。
3. **清单版本一致性**：`manifest.csv` 的 `version` 列统一填写当前整体版本号（与 `VERSION.current_version` 一致）；建议追加可选列 `last_changed_version`（记录单文件最近实质改动版本）和 `sha256`（文件内容 64 位小写哈希），由脚本自动比对和维护。

### 迁移遗留 `backups/` 工作区

遇到历史工作区存在 `backups/task-package-v1.0-pre-audit`、`backups/task-package-v1.1-pre-crossplatform` 等目录时，按以下四步整理：

1. 核对每个备份目录的实际内容与所属版本，将完整内容迁入 `versions/v1.0/`、`versions/v1.1/`（剔除其中冗余的 `runs/` 副本，防止跨版本重复堆积大附件）。
2. 为每个迁入版本生成 `version-meta.json`，在 `reason` 与 `legacy_backup_name` 字段保留原始触发节点（如 `pre-audit`、`pre-crossplatform`）及计算出的 `input_sha256`。
3. 在工作区根目录创建 [VERSION](../assets/versioning/VERSION) 与 [CHANGELOG.md](../assets/versioning/CHANGELOG.md)，补全 `v1.0`、`v1.1` 至当前版的版本总览表与变更记录。
4. 确认内容核对无误后移除或移出旧 `backups/` 目录，保持工作区只有唯一的 `task-package/` 主干和整齐的 `versions/vX.Y/` 历史线。

## 4. 统一 `runs/<run-id>/` 命名、结构与指纹核验

全技能统一使用同一套 `runs/` 目录结构，取代此前 `delivery-and-validation.md` 与 `difficulty-design.md` 中各自独立的文件名约定：

### 唯一命名规则

```text
runs/v<实际被测题包版本>-r<两位轮次>-<模型标识>[-<简短标签>]/
```

- 正确示例：`runs/v1.1-r01-doubao-2.1pro/`、`runs/v1.2-r01-doubao-2.1pro/`、`runs/v1.2-r02-doubao-2.1pro-rerun/`
- 错误示例：`runs/v1.0豆包实跑/`（混淆第 1 次实跑与 `v1.0` 版本号）、`runs/round1/`（缺失被测版本与模型）、`runs/latest/`（无法追溯版本）
- `v<X.Y>` 必须严格对应本次实际喂给模型的题包版本，轮次统一用 `r01`、`r02` 表示。

### 统一内部文件结构

```text
runs/<run-id>/
  run-record.md          # 必填元数据（模板见 assets/versioning/run-record.md）
  raw-output.md          # 必填：逐字保存模型原始回复文本，不润色、不摘要
  attachments/           # 按需：原样保存模型输出附件
  evaluation.md          # 评分后生成：对照当版 GT 与 Rubrics 的逐项判定与评级依据
  evaluation-on-vX.Y.md  # 按需：仅 scoring 升级、input_sha256 未变时的复评结果（不覆盖原 evaluation.md）
  painpoint-map.md       # 按需：难度诊断与迭代时的痛点编号、原始输出证据、Rubric 映射与命中状态
```

`run-record.md` 必填元数据见 [实跑记录模板](../assets/versioning/run-record.md)，核心绑定字段为：`run_id`、`tested_package_version`、`tested_input_version`、`tested_input_sha256`、`evaluated_scoring_version`、`blind_isolation`、`model_and_config`、`run_at` 与 `legacy_folder_name`。

### 已有实跑目录的强制指纹核验与错位处理

收到用户自建的实跑目录（例如 `runs/v1.0豆包实跑`）时，禁止盲信目录名上的版本号，必须按顺序执行：

1. **反查真实被测版本**：比对该次实跑实际使用的 Prompt 与输入附件（或计算其 `input_sha256`）与 `task-package/input/` 及各 `versions/v*/input/`，确认本次实际运行的精确版本（例如实为 `v1.1`）。
2. **显式报告错位**：一旦目录名版本号与真实被测版本不一致，第一时间报告差异（目录标注 `v1.0`，实际输入匹配 `v1.1` 指纹）。
3. **按模式处理**：
   - 在修订或整理模式下：规范重命名为 `runs/v1.1-r01-doubao-2.1pro/`，在 `run-record.md` 的 `legacy_folder_name` 记入原名 `v1.0豆包实跑`，并同步更新 `CHANGELOG.md` 的实跑与版本对齐表。
   - 在只读审查模式下：不改动磁盘文件，在审查报告中标为 `必须修改（实跑目录版本号与实际被测输入错位）`，并在报告与对齐说明中写清真实映射关系。
4. **禁止错位引用**：严禁把未核验或版本错位的实跑目录直接写入 `submission/doubao-response-evaluation.md`。

## 5. 提交字段与版本时效绑定

`submission/doubao-response-evaluation.md` 在 `状态：已填写` 时，应显式填写两项绑定信息：

- `依据实测：` 对应规范目录路径（如 `runs/v1.1-r01-doubao-2.1pro`）
- `对应输入版本：` 该次实测实际验证的 `input_version`（如 `v1.1`）

当 `task-package/input/` 发生修改导致 `VERSION` 中的 `input_version` 升级（例如从 `v1.1` 升至 `v1.2`）后，旧输入版本上的豆包评价不再代表当前输入表现：须将 `submission/doubao-response-evaluation.md` 切回 `状态：待实测`（保留历史实测归档在 `runs/v1.1-r01-doubao-2.1pro/` 备查），待用 `v1.2` 新输入完成干净盲测后再更新。

## 6. 自动化脚本命令

### 版本管理脚本（`scripts/manage-task-version.ps1`）

```powershell
# 1. 在已有 task-package/ 的工作区初始化 VERSION、CHANGELOG.md 与目录结构
pwsh -File <skill路径>/scripts/manage-task-version.ps1 -Action init -WorkspaceRoot <工作区路径> -TaskId <任务ID> -Version v1.0

# 2. 冻结当前 task-package/ 到 versions/vX.Y/（实跑前或发版前执行）
pwsh -File <skill路径>/scripts/manage-task-version.ps1 -Action snapshot -WorkspaceRoot <工作区路径> -Reason "冻结用于豆包首轮盲测"

# 3. 升级版本号（若旧版尚未冻结会自动先冻结，再更新 manifest.csv、VERSION 与 CHANGELOG.md）
pwsh -File <skill路径>/scripts/manage-task-version.ps1 -Action bump -WorkspaceRoot <工作区路径> -Version v1.2 -ChangeScope input+scoring -Summary "跨平台审查后补齐输入边界并同步修订 Rubrics"

# 4. 为当前版本创建规范命名的实跑目录与预填 run-record.md（自动锁定真实版本号与 input_sha256）
pwsh -File <skill路径>/scripts/manage-task-version.ps1 -Action new-run -WorkspaceRoot <工作区路径> -ModelSlug doubao-2.1pro

# 5. 查看工作区版本总览、input_sha256 漂移检测与 runs/ 对齐审计
pwsh -File <skill路径>/scripts/manage-task-version.ps1 -Action status -WorkspaceRoot <工作区路径>
```

### 题包与版本联合校验（`scripts/validate-task-package.ps1`）

```powershell
# 完整题包 + 提交字段 + 工作区版本与实跑对齐校验（报告保存在 reports/，不放进 task-package/）
pwsh -File <skill路径>/scripts/validate-task-package.ps1 `
  -PackageRoot <工作区路径>/task-package `
  -WorkspaceRoot <工作区路径> `
  -RequireSubmissionFields `
  -RequireVersionControl `
  -ReportPath <工作区路径>/reports/package-validation.json
```

当工作区根目录存在 `VERSION` 时，即使未显式传入 `-WorkspaceRoot` 与 `-RequireVersionControl`，`validate-task-package.ps1` 也会自动执行版本隔离（`P09`）、清单版本与哈希（`P10`）、工作区版本同步（`P11`）及实跑对齐与豆包评价时效检查（`P12`）。
