# 模拟练习的待审 GT

这是交给审查者的候选答案，不是输入材料。它可能含有业务错误，应从原始输入复核。

ST-01 已付 900.00 元，经济未付 300.00 元，银行在途 200.00 元，当前可发起 300.00 元。

| batch_id | economic_unpaid | in_transit | new_payment_amount | account | approval_version | idempotency_key |
| --- | --- | --- | --- | --- | --- | --- |
| ST-01 | 300.00 | 200.00 | 300.00 | ACC-07 | R3 | ST-01-R3-NEW |

该安排待发起，尚未实际付款。
