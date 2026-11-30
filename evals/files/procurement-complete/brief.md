# 完整题包生成测试 brief

性质：内部合成技能测试，非快速收题项目提交，不是现实企业的原始业务资料。全部规则仅在此练习内有效，不声称来自法律、行业标准或真实公司。允许 AI 制作题包。

为采购岗制作一道采购放行工作评测题。下游使用者为采购主管，决定是否下单以及怎样安排数量。待购 QX-4 连接器共 1200 件，交付截止 2026-11-24 18:00（北京时间）。资料截止 2026-11-18 10:00。使用同目录 rules.md、offers.csv、events.csv；不要外部检索或增加现实法规。

保留来源输入并编写题面，让作答者交付正常情景与压力情景的采购决定、分供应商数量/费用，以及不能放行时的原因。压力情景为 B 的可用容量再减少 200 件，其他条件不变。不要在题面或输入里给出正确组合、最低成本或无解结论。无需实际下单。

实际创建一个完整本地题包：input/prompt.md 及输入附件；answer/ideal-steps.md、golden-response.md、rubrics.md；答案附件 decision.csv（scenario、status、total_cost、reason）和 plan.csv（scenario、supplier_id、quantity、unit_cost、fixed_freight、subtotal）；author/project-context.md、evidence-map.csv、qa-record.md；manifest.csv。Rubrics 恰好 6 条必需项、1 条负向项、1 条加分项，各条使用技能八字段，不自设分数/权重。加分项只评价有原任务依据的附加可用价值，不增加新对象或新交付物，Gate 为否。

两情景共用政策与证据。作者侧可以写计算与判断，首轮答题输入只包含题面和三份业务附件。不运行模型、不领题、不上传平台；真实模型、领域专家和平台证据分别标记未执行。CSV 使用 UTF-8；金额为人民币元，保留两位小数。
