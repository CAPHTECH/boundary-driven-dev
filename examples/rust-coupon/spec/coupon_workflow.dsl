mode bmc
horizon 6

states idle, planned, committed, rejected
initial idle

roles service
flags validated, applied
int uses 0..2
init uses == 0

transition plan_ok: idle -> planned by service when not applied set validated
transition plan_invalid: idle -> rejected by service when not applied
transition replan_ok: planned -> planned by service when validated and not applied
transition commit_ok: planned -> committed by service when validated and not applied and uses == 0 set applied inc uses
transition commit_blocked: committed -> committed by service when applied

# Planning is read-only and never increments coupon usage.
forbid_state planned when uses != 0

# Commit requires prior validation and prevents double-apply on a single-use coupon.
require_before committed validated
require_before committed applied
forbid_state committed when uses != 1
forbid_state rejected when applied
