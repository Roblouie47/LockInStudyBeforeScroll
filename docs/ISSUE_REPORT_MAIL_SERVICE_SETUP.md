# Issue Report Mail Service Setup

This app now supports two delivery modes for Contact Support -> Report Issue:

1. Mail service mode (preferred for automatic routing):
- The app sends JSON directly to your backend endpoint.
- Backend sends email to roblouie670@gmail.com.

2. Fallback mode:
- If backend is not configured or fails, app opens device email flow.

## 1) Configure app build-time env vars

Set these Dart defines when building/running:

- ISSUE_REPORT_ENDPOINT
- ISSUE_REPORT_AUTH_TOKEN (optional but recommended)

Example:

flutter run \
  --dart-define=ISSUE_REPORT_ENDPOINT=https://your-api.example.com/support/issue-report \
  --dart-define=ISSUE_REPORT_AUTH_TOKEN=replace-with-long-random-secret

## 2) Backend request contract

Method: POST
Content-Type: application/json
Authorization: Bearer <token> (if token provided)

Payload shape:

{
  "user_id": "user-1710612345678",
  "timestamp_utc": "2026-03-16T10:00:00.000Z",
  "platform": "android",
  "title": "Issue title",
  "description": "Issue details",
  "target_email": "roblouie670@gmail.com",
  "attachment_included": true,
  "screenshot": {
    "file_name": "screenshot.png",
    "mime_type": "image/png",
    "bytes_base64": "..."
  }
}

Notes:
- screenshot is optional.
- Large screenshots are not inlined by app (>2 MB) and will be omitted.

## 3) Backend response rules

Return 2xx to mark report as delivered successfully.
Any non-2xx causes app fallback to email-app flow.

## 4) Minimal backend example (Node/Express + Resend)

```js
import express from 'express';
import { Resend } from 'resend';

const app = express();
app.use(express.json({ limit: '5mb' }));

const AUTH = process.env.ISSUE_REPORT_AUTH_TOKEN;
const resend = new Resend(process.env.RESEND_API_KEY);

app.post('/support/issue-report', async (req, res) => {
  try {
    const auth = req.headers.authorization || '';
    if (AUTH && auth !== `Bearer ${AUTH}`) {
      return res.status(401).json({ error: 'unauthorized' });
    }

    const {
      user_id,
      timestamp_utc,
      platform,
      title,
      description,
      target_email,
      attachment_included,
      screenshot,
    } = req.body || {};

    if (!title || !description || !target_email) {
      return res.status(400).json({ error: 'invalid_payload' });
    }

    const lines = [
      'Issue report (Contact Support -> Report Issue)',
      '',
      `User ID: ${user_id || 'unknown'}`,
      `Timestamp (UTC): ${timestamp_utc || 'unknown'}`,
      `Platform: ${platform || 'unknown'}`,
      '',
      'Title:',
      `${title}`,
      '',
      'Description:',
      `${description}`,
      '',
      `Attachment included: ${attachment_included ? 'yes' : 'no'}`,
    ];

    const attachments = [];
    if (screenshot?.bytes_base64 && screenshot?.file_name) {
      attachments.push({
        filename: screenshot.file_name,
        content: screenshot.bytes_base64,
      });
    }

    await resend.emails.send({
      from: 'Issue Bot <issues@yourdomain.com>',
      to: [target_email],
      subject: `[LockIn Issue Report] ${title}`,
      text: lines.join('\n'),
      attachments,
    });

    return res.status(204).send();
  } catch (e) {
    return res.status(500).json({ error: 'server_error' });
  }
});

app.listen(3000);
```

## 5) Security recommendations

- Always require Bearer token auth for this endpoint.
- Rate-limit by IP/device identifier.
- Sanitize and log request metadata safely.
- Do not execute user-submitted content.
