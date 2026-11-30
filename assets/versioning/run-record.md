# 实跑记录（Run Record）

- run_id: v1.0-r01-doubao-2.1pro
- tested_package_version: v1.0
- tested_input_version: v1.0
- tested_input_sha256: <64-hex-sha256-of-input-tree>
- evaluated_scoring_version: v1.0
- blind_isolation: clean_blind
- model_and_config: 豆包工作任务模式（2.1 Pro） / 云电脑 / 推理强度高（待实测核实）
- run_at: YYYY-MM-DDTHH:MM:SS+08:00
- elapsed_time: 未采集
- platform_score: 未采集
- platform_steps: 未采集
- answer_share_link: 未提供
- feedback_link: 未提供
- legacy_folder_name: 无

## 输入清单核验

列出本次实际喂给模型的 Prompt 与输入附件文件名，并说明与 `versions/<tested_package_version>/input/` 或当前 `task-package/input/` 的一致性核验结果。

## 产物索引

- 原始回复文本：`raw-output.md`
- 模型输出附件：`attachments/`（无附件写无）
- 逐项评分记录：`evaluation.md`（按新评分口径复评时另存 `evaluation-on-v<X.Y>.md`，不覆盖原文件）
- 痛点归因映射：`painpoint-map.md`（提难迭代时按需填写）

## 隔离与污染说明

确认首轮仅输入 Prompt 与输入附件，未携带 Golden Response、Ideal Steps、Rubrics、作者台账或上轮评分结论；若存在上下文继承或信息泄露，将 `blind_isolation` 改为 `contaminated` 并说明污染范围。
