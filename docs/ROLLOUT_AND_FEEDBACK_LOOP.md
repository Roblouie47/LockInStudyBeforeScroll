# Rollout Strategy And Feedback Loop

## 1) Staged rollout policy (never 100% first)
- Phase 1: production staged rollout at 10%.
- Phase 2: increase to 25% after 48 hours if crash/ANR/review signals are healthy.
- Phase 3: increase to 50% after day 5 if metrics remain stable.
- Phase 4: move to 100% only after day 14 checks pass.

The CI workflow deploys initial release as production staged rollout with userFraction 0.10.

## 2) First 14-day daily monitoring checklist
Run this every day for first two weeks:
- Check crash-free users and top crash clusters in Play Console/Firebase.
- Check ANR rate and top ANR traces.
- Read new 1-star and 2-star reviews; tag complaint themes.
- Review refund requests and top refund reasons.
- Verify Day-1 activation and first-session unlock success trends.
- Confirm support inbox SLA is met (24h weekdays).

## 3) Rapid patch policy
- Hotfix target for severe lock failures: same day.
- Patch target for major onboarding/billing issues: within 48 hours.
- Patch target for non-critical UX improvements: within 7 days.

## 4) Release notes communication policy
Every patch must include:
- What was fixed
- Who is affected
- Any behavior change
- Remaining known limitations

Release notes source file:
- docs/release-notes/en-US.txt

## 5) Metrics to watch first 30 days
- Day-1 activation rate
- First-session unlock success rate
- Crash-free users
- ANR rate
- 7-day paid retention
- Refund rate and top reasons
- Average rating trend and top complaint themes

In-app KPI view:
- Statistics -> Paid App Success Metrics (First 30 Days)
