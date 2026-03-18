# Staged Rollout Plan

## Rollout phases

### Phase 0: Internal + closed track
- Duration: 24-48 hours
- Scope: internal team and trusted testers
- Goal: verify lock reliability and generation quality on real devices

Exit criteria:
- No blocker lock bypass reports
- No crash clusters in lock/generation flows

### Phase 1: 5-10% production rollout
- Duration: first 48-72 hours
- Scope: small percentage of production users

Monitor checkpoints (every 12 hours):
- Crash and ANR trend
- Lock event continuity
- Quiz generation fail-reason distribution
- Support ticket severity

### Phase 2: 25%
- Enter only if Phase 1 thresholds are green for 48h

### Phase 3: 50%
- Enter only if no high-severity regressions are active

### Phase 4: 100%
- Full rollout after stable trend and support readiness confirmation

## Success thresholds

- Crash-free users >= 99.5%
- ANR <= 0.3%
- No confirmed lock-bypass defect
- No sustained severe generation-failure spike

## Rollback conditions

Immediate rollback if any of the below is true:
- Confirmed unlock bypass vulnerability
- Sustained crash/ANR regression above threshold
- Broad lock trigger failure after update
- Critical policy or privacy mismatch discovered

## Rollback playbook

1. Halt rollout in Play Console.
2. Promote last known stable release.
3. Publish incident note to support team.
4. Open hotfix branch with reproduction details and event evidence.
5. Re-enter rollout from Phase 0 after fix.

## Owners

- Release owner: ____________________
- Monitoring owner: _________________
- Support owner: ____________________
- Final approver: ___________________
