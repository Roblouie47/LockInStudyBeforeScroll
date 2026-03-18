# Support Triage Templates

Use these templates for first-response handling of top incidents.

## 1) Lock not triggering

Template:
"Thanks for reporting this. Please confirm Usage Access and Overlay permissions are enabled for LockIn, then open a locked app again. If it still does not trigger, share your Android version, device model, and whether Accessibility mode is enabled."

Agent checklist:
- [ ] Confirm locked app is selected in lock list
- [ ] Confirm permissions are enabled
- [ ] Confirm monitoring service is active
- [ ] Ask for reproduction steps and timestamp

## 2) Permission setup confusion

Template:
"LockIn needs Usage Access and Overlay permissions to show the quiz lock before selected apps open. We can guide you through each setting page now."

Agent checklist:
- [ ] Send step-by-step permission walkthrough
- [ ] Clarify why each permission is required
- [ ] Confirm user can complete setup without errors

## 3) AI-only generation failed

Template:
"AI-only mode requires a valid GPT4All local API response. Please ensure your local endpoint is running and reachable, then retry generation. You can also switch off AI-only mode to use offline fallback generation."

Agent checklist:
- [ ] Check if AI-only mode is enabled
- [ ] Validate endpoint availability
- [ ] Collect fail reason shown in report/toast
- [ ] Offer fallback mode if user accepts

## 4) Extraction problem (PDF/DOCX/PPTX)

Template:
"Please retry with the same file and share the file type and approximate size. If possible, also test with a simplified file export to verify extraction compatibility."

Agent checklist:
- [ ] Confirm file type and extension
- [ ] Confirm if text can be selected in source file
- [ ] Ask for whether issue is format-specific
- [ ] Capture timestamp and app version

## Severity mapping

- High: lock bypass, data-loss, app crash loops
- Medium: lock not triggering on some devices, AI-only generation unavailable
- Low: cosmetic/report formatting issues

## Escalation rule

Escalate immediately to engineering if issue is High severity or reproducible on 2+ device models.
