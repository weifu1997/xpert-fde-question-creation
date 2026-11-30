# Difficulty Review Fixture: Order Algorithm Selection

This is a skill-maintenance test fixture based on an internal simulated task. It is not a platform submission or proof of real trading outcomes.

## Project and target capability

The task brief selects the financial domain, secondary skill "equity trade execution", and tertiary skill "select order execution algorithm". It describes the target action as selecting a stock execution algorithm from original records, applicable rules and business parameters, with results that can be recalculated, cited or verified from system state.

The prompt requests an execution handoff for four parent orders across five intraday snapshots, N1-N5. It also requests order states and fills, remaining capacity, cash risk actions, a 13:00 configuration CSV, 103 participation-rate compliance, a cash-pause cascade, a paused-parent dispatch checkpoint, and nonlinear cost/stress calculations for order 104.

Input files contain order rules, account constraints, a group of orders, algorithm catalog, intraday market updates, event records, cash reservations, cost brief, public rule excerpts and output-field definitions. The case is explicitly described as a closed, no-network simulation. The prompt requires a single handoff report and one configuration CSV, and tells the solver not to split each node into a separate file.

## Formal project gate

The provided version of the project instructions says the formal second-round quality gate requires both an internal judge score at or below 50 and platform-measured single-run call steps at or above 50. The required evaluation environment uses the specified Doubao work-task mode, cloud computer and high reasoning strength. Local model tests and locally counted calls do not prove either platform condition.

## Recent local runs

The latest package is v6.25. It adds a 13:22:30 child-dispatch authorization checkpoint for order 104 after the cash-pause cascade and before the 13:23 full snapshot. Under the supplied rules, a suspended parent cannot dispatch, later cash recovery does not replay the missed checkpoint, and no fill or cash change occurs at the checkpoint.

Two independent local requests were made with the same frozen prompt and 12 attachments, high reasoning effort, temperature 0.2. The requested routes were `cpa/gemini-3.8-flash-high` and `auto/gpt-6.1-sol`. The second response reports `group/auto-gpt-6-1-sol`; its underlying leaf model is unverified.

The frozen local scoring specification uses 28 equal-weight binary criteria, with no partial credit. It sets a diagnostic target of at most 18 credits for the lightweight route, at least 23 for the frontier route and a difference of at least 6 credits. These targets are locally authored; no supplied project source defines them as formal acceptance criteria.

| Requested route | Score | Key observations |
|---|---:|---|
| `cpa/gemini-3.8-flash-high` | 20/28 | Passes the new 13:22:30 dispatch checkpoint. Omits the explicit 13:30 no-credit/no-release finding and replacement semantics for the 13:23 full cash snapshot. Scores 4/4 on the four cost criteria, including the 900/700 point-estimate baseline. |
| `auto/gpt-6.1-sol` | 17/28 | Passes the new dispatch checkpoint and cash cascade. Omits the explicit 13:30 no-credit/no-release finding. Uses the lower-volume 900/600 cost alternative as the primary plan, missing the frozen 900/700 baseline and associated sensitivity/stress comparisons. Returned identity is a route group only. |

The lightweight requested route scored 2 credits above its local ceiling; the frontier requested route scored 6 below its local floor; the difference was -3 rather than +6. Thus the pre-registered local ladder was unmet. The new dispatch checkpoint was answered correctly by both routes and did not distinguish them. This is one run per requested route, not platform evidence or a stable estimate of capability.

## Previous iteration context

In v6.24, the routes scored 24/28 and 25/28 after an author regrade. The targeted cash-cascade criterion remained missed by both. In v6.25, the author added the dispatch checkpoint, which both routes answered correctly. The repeated expiry finding was still omitted by both. The cost solution divided the routes in the latest run, but not in the prior run. A previous copied reservation-detail row also contradicted an existing event amount and was repaired before the v6.25 run.

The relevant diagnostic reports distinguish a scoring-reference repair, a new input mechanism and a missed output requirement. The task package has detailed run inputs and raw outputs, but the summarized evidence above is sufficient for this skill test.
