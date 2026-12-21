# OpnForms intake service: spec

**Audience:** backend team (service runs on our Oracle VPS)
**Status:** implemented in the `medcortico_business` repo: `POST /api/v1/webhooks/opnforms/leads` (`app/services/leadmate_webhook_service.py`). The §7 WhatsApp sender (`app/services/leadmate_whatsapp_sender.py`, every 60 s since the WhatsApp templates change) and the Spring Edge status webhook (`POST /api/v1/webhooks/springedge/status`) are implemented there too, but only on the `alpha`/`beta` branches (test server); production gets them with the WhatsApp feature (`docs/whatsapp-templates-campaigns.md` §7). Not implemented: the durable spool in §5.1 (a failed call returns 5xx and must be retried from OpnForms) and the rate limit in §2 (the 256 KB body limit is in place).
**Database side:** done, in `supabase/sql/09_production_rewrite.sql` and tested by `supabase/tests/run.sh`

## 1. What it does

```
OpnForms ──POST──▶ intake service (VPS) ──RPC──▶ Supabase: ingest_form_lead()
  (website form)    verify · map · spool           ├─ lead (new, or matched to an existing one)
                                                    ├─ interaction "form_submission"
                                                    ├─ first call task for the assignee
                                                    └─ whatsapp_messages row: status 'scheduled'
                                                                   │
                         existing daily sender (BSP) ◀─────────────┘ picks up scheduled_at <= now()
```

The service is thin. It does four things:
1. Checks that the request really came from OpnForms.
2. Maps OpnForms field IDs to named fields.
3. Calls one Postgres function, which does everything else in a single transaction.
4. Makes sure no submission is lost.

These are handled in the database, not in the service:
- deduplication;
- idempotency;
- phone normalization;
- choosing the assignee;
- the send-time window;
- which WhatsApp template to use.

Admins change those settings in the LeadMate app (`intake_settings`, `whatsapp_send_preferences`), so the service never needs redeploying for them.

## 2. Endpoint

`POST /webhooks/opnforms`. Public HTTPS only, behind the existing reverse proxy.

| Rule | Value |
|---|---|
| Max body | 256 KB (reject larger with `413`) |
| Content-Type | `application/json` |
| Rate limit | 60 requests/min per IP (`429`) |
| Respond within | **3 s**. OpnForms times out at 5 s and does **not** retry automatically. |

### 2.1 What OpnForms sends

This is OpnForm's generic webhook integration. The shape below was checked against OpnForm's source (`AbstractIntegrationHandler::formatWebhookData`) in Dec 2026:

```json
{
  "form_id": 123,
  "form_title": "Medical practice form",
  "form_slug": "medical-practice-form",
  "submission_id": 456,
  "data": {
    "b3521bc0-5771-431e-9d9c-a874c98a35ed": { "value": "ABC Medical Clinic", "name": "Practice name", "type": "text" },
    "d0a7b88a-cab1-4b4b-853b-15fa84833331": { "value": "+91 98765 43210", "name": "Contact phone", "type": "phone_number" }
  },
  "submission": { "Practice name": "ABC Medical Clinic", "Contact phone": "+91 98765 43210" },
  "meta": { "attribution": { "utm_source": "instagram" } }
}
```

A few things to note about this payload:
- `data` is keyed by **field ID**, and every entry is `{value, name, type}`. Use `data`.
- `submission`, keyed by field name, is a legacy format. Use it only as a fallback.
- There is **no timestamp**. Use the time you receive the request.
- `submission_id` is only present when OpnForms has one, so plan for it to be missing (see §4).
- The format in `.agents/planning/webhook-integration-spec.md`, with flat `data` values, `submitted_at` and `x-opnforms-signature`, is **out of date**. Do not build against it.

### 2.2 Verify the signature

1. In OpnForms, open Form → Integrations → Webhook and set a **webhook secret** of at least 12 characters. Use 32 random bytes.
2. OpnForms then sends `X-Webhook-Signature: sha256=<hex HMAC-SHA256 of the raw body>`.
3. Compute the HMAC over the **raw request bytes**, before any JSON parsing or re-serialisation.
4. Compare with a constant-time comparison: `crypto.timingSafeEqual` on two **Buffers** of the same length, or `hmac.compare_digest`.
5. If the header is missing or wrong, return `401` and do nothing else.
6. Check `form_slug` (or `form_id`) against the allow-list in `FORM_ORGS` (§6). If it is unknown, return `404`.

```js
const sig = req.get('X-Webhook-Signature') || '';
const expected = 'sha256=' + crypto.createHmac('sha256', SECRET).update(rawBody).digest('hex');
const ok = sig.length === expected.length &&
           crypto.timingSafeEqual(Buffer.from(sig), Buffer.from(expected));
```

## 3. Field mapping

Field IDs come from the live form definition in [`opnforms-form-fields.json`](opnforms-form-fields.json), exported from OpnForms (47 fields). Every ID below has been checked against it.
- Read `data[id].value` first. If the ID is missing, look up the same field by its **exact** name in `submission`, so the mapping survives someone recreating a field in the form editor. Use the names exactly as in the JSON; note the form's own spelling "Custom speciality 5".
- Trim every string.
- Treat empty strings as absent.
- "Practice information" (`654786bc-…`, type `nf-text`) is a static text block on the form, not a question. It has no value, so ignore it.
- Required on the form: Practice name, Contact name, Contact phone, Doctor count. Everything else may be missing.

### 3.1 Lead fields: `p_payload.lead`

| `lead.` key | Source field | ID | Notes |
|---|---|---|---|
| `name` | Practice name | `b3521bc0-5771-431e-9d9c-a874c98a35ed` | Shown as the lead name in the app. If empty, falls back to `contact_name`. ⚠ See open question Q3. |
| `practice_name` | Practice name | `b3521bc0-…` | |
| `contact_name` | Contact name | `f80371d0-132f-4faf-b548-9d553d1c0c02` | The person we call. The WhatsApp `first_name` comes from this. |
| `phone` | Contact phone | `d0a7b88a-cab1-4b4b-853b-15fa84833331` | Send as typed. The DB normalizes it to `+<country><number>` using `intake_settings.default_country_code`. |
| `email` | Contact email | `209ca33d-2771-4c12-bf13-98fa1b49b1dd` | |
| `instagram` | Instagram | `d3ba2b1e-9286-4571-9dd4-e490b3a160b9` | Turn the URL into a handle: `https://instagram.com/abc.clinic/` → `@abc.clinic`. Pass anything that is not a URL through unchanged. |
| `interest` | Appointment type | `bc940574-451e-4b66-b91e-41c93db533f6` | |
| `specialty` | Specialization 1, or Custom specialty 1 if set | `e2ec8f79-…` / `ee1f937d-…` | |
| `location` | (no field on the current form) | | Omit. |
| `notes` | Generated summary, see §3.3 | | Saved to `leads.memory`, the notes box in the app. |

At least one of `phone` or `email` is required, or the DB rejects the submission. Phone is required on the form, so this should never happen.

### 3.2 Everything else: `p_payload.form_data`

This is stored in `leads.form_data` and shown on the lead's profile. Use these keys:

| `form_data.` key | Field | ID |
|---|---|---|
| `practice_name` | Practice name | `b3521bc0-5771-431e-9d9c-a874c98a35ed` |
| `contact_name` | Contact name | `f80371d0-132f-4faf-b548-9d553d1c0c02` |
| `contact_email` | Contact email | `209ca33d-2771-4c12-bf13-98fa1b49b1dd` |
| `contact_phone` | Contact phone, as typed | `d0a7b88a-cab1-4b4b-853b-15fa84833331` |
| `appointment_type` | Appointment type | `bc940574-451e-4b66-b91e-41c93db533f6` |
| `consultation_info` | Consultation info 1 | `1eeab04e-136d-4951-a59a-770b1cb66f36` |
| `extra_info` | Extra info | `90cfda6e-7ed0-4be9-a559-74059d313e3b` |
| `google_profile` | Google profile | `755c7d21-aed6-4700-a696-72f5b597f8a6` |
| `instagram` | Instagram, as typed | `d3ba2b1e-9286-4571-9dd4-e490b3a160b9` |
| `social_content` | Social content | `4f4fccb4-28d8-4039-bfda-8e56a9356eb5` |
| `doctor_count` | Doctor count, as a number | `af20961a-a597-4ad2-9379-48006837f4ab` |
| `doctors[]` | One object per doctor with a name; fields in the table below | |
| `utm` | `meta.attribution` from the payload, if present | |

`doctors[]`: for doctor *n* (1–5), include an entry only when its name is filled in.

| key | Doctor 1 | Doctor 2 | Doctor 3 | Doctor 4 | Doctor 5 |
|---|---|---|---|---|---|
| `name` | `e48cc901-a01d-4fd6-9a85-2f90dde27c12` | `fe3941f3-4731-4a2c-a450-8fc4ea3a3212` | `83d0ba31-0cb4-42ae-a70c-ceb0c3bfd4d1` | `bfbeef00-e5c9-48e2-a25d-3318a57ee034` | `d4c6f797-88f9-494a-8177-348f60a7b674` |
| `specialization` | `e2ec8f79-b550-416a-bb00-6b42379d6839` | `8f8661b2-7620-4a2d-baea-4dfefdfc83a0` | `bcf38b9f-8419-44cd-85aa-2fe6112fbbd3` | `fda8e2bd-df5e-4a9f-8a49-15f7f6fdb758` | `bcdd64dc-181d-4128-87ad-8f0ced22abb9` |
| `custom_specialty` | `ee1f937d-06e1-40a1-a1fe-6cd112733ec4` | `af1fe8b3-389c-4c5c-8b16-c40fe0f8fefb` | `d9fde737-5663-4ac8-b2a4-ad9092ec637e` | `4ee06dc6-cd2d-4cd6-9e4c-f13f04fbd06b` | `22fc608d-343c-4300-bc78-1fd40e865e18` |
| `offline_rate` | `940de0c5-019b-40e6-ae3d-acdd59b02d6f` | `d440c7c5-5cf9-4bcc-acaf-4f3326dbea98` | `84075fa4-e1ab-4b8f-841b-33bbce68286e` | `a0fb4ce2-f093-426a-a05b-92663b798f60` | `4be72ccf-8bf1-4261-b8ca-e79a0d3ec5fe` |
| `offline_schedule` | `cdce79e6-c4e7-4154-bd91-51c54f8f94cf` | `9ad316bd-f1c7-4e2f-b3d9-7523f33e7399` | `fa2176bd-d681-4ccd-8258-989254154afd` | `9e282ab9-4b14-496b-8226-61e2b55b7422` | `6a1a5437-a39e-4a2b-ad4e-24b66deecca4` |
| `online_rate` | `9e19ec23-87bb-4b00-9a38-683aa4205d7d` | `f4ca46cb-6019-4a3d-a8ef-4bbfa61c4e71` | `bb1e909a-6f69-41ce-916c-a28cabad2a46` | `39a33b36-a418-43de-8f47-df89c0235c5c` | `96f8f3e7-fa7a-4e26-b893-9e61bbbf452b` |
| `online_schedule` | `f13e49ea-d307-4ad4-b15f-ea7e20f69b97` | `99e5bcba-8ee8-4360-a407-e30de2e8c3e0` | `5f65fb7c-e9f3-47f5-b550-7a433f4f9666` | `13ca88cc-0540-4dd5-b8d0-4b8d1aeef99e` | `e74a0d6b-0ea7-46d6-8c04-cc833685036c` |

Any `data` entry whose ID is not in this list goes into `form_data.other`, as `{ "<field name>": value }`. New form questions then still reach the app without a code change.

### 3.3 `lead.notes` (short, human-readable)

```
Contact: Dr. Rajesh Kumar · rajesh@abcmedical.com
3 doctors: Dr. Kumar (Cardiology), Dr. Sharma (General Medicine), Dr. Patel (Pediatrics)
Wants: New Patient Consultation
<extra_info, if any>
```

## 4. Idempotency key

`p_payload.submission_id` is required. Build it as follows:
- if OpnForms sent `submission_id`, use `"<form_id>:<submission_id>"`;
- otherwise use `"sha256:" + hex(sha256(rawBody))`.

The database stores one row per `(source, submission_id)` in `form_submissions`. Sending the same key again is harmless: it returns `{"status":"replayed"}` and changes nothing.

## 5. Call the database

```
POST {SUPABASE_URL}/rest/v1/rpc/ingest_form_lead
apikey: {SUPABASE_SERVICE_ROLE_KEY}
Authorization: Bearer {SUPABASE_SERVICE_ROLE_KEY}
Content-Type: application/json

{ "p_payload": {
    "organization_id": "<from FORM_ORGS>",
    "source": "opnforms",
    "form_id": "medical-practice-form",
    "submission_id": "123:456",
    "submitted_at": "2026-12-15T10:30:00Z",
    "lead": { "name": "ABC Medical Clinic", "practice_name": "ABC Medical Clinic",
              "contact_name": "Dr. Rajesh Kumar", "phone": "+91 98765 43210",
              "email": "rajesh@abcmedical.com", "instagram": "@abcmedical",
              "interest": "New Patient Consultation", "specialty": "Cardiology",
              "notes": "Contact: Dr. Rajesh Kumar · …" },
    "form_data": { "...": "§3.2" },
    "raw": { "...": "the original OpnForms body, unchanged" }
} }
```

- `submitted_at` is the time the service received the request.
- `raw` is the original OpnForms body, unchanged.
- Only the `service_role` key can call this function. App users get `permission denied`.

A successful call returns `200`:

```json
{ "status": "created",            // created | duplicate | replayed
  "lead_id": "uuid",
  "task_id": "uuid",              // null if an open call already existed
  "message_id": "uuid",           // null: no template configured, no phone, do-not-call, or already queued once
  "message_scheduled_at": "2026-12-15T12:30:00Z" }
```

What the function does, all in one transaction:

| Case | Result |
|---|---|
| **New person** | Lead with `status='new'` and `source='opnforms'`, assigned to `intake_settings.default_assignee_id`. A `form_submission` interaction. A call task due today + `follow_up_days`, in the org's timezone. |
| **Known person**: same phone (matched on digits, or the last 10 digits) or same email | No new lead. Updates `form_data`. Fills only the lead's **blank** fields. A lead that was `not-interested`, `cant-afford` or `no-response` goes back to `follow-up`. Logs the interaction. Adds a call task only if none is open. |
| **WhatsApp** | Queues `intake_settings.initial_template_name` **once per lead, ever**, enforced by a unique index. Only when the lead has a phone and is not `do-not-call`. `scheduled_at` is now: the first message goes out on the sender's next run (within a minute), at any hour. It is not held for the sending window. |

### 5.1 Errors and retries

The rule that matters: never lose a submission. OpnForms will not resend it.

1. **Spool first.** As soon as the signature checks out, write `{key, organization_id, rpc_body, attempts, next_try_at, last_error}` to a durable local queue: SQLite or a table in our existing backend DB. Then try the RPC with a **2.5 s timeout**.
2. **What to return to OpnForms:**
   - RPC succeeded → `200 {"status": …}`, and delete the spooled item.
   - Transient failure (timeout, network error, PostgREST `5xx`, `429`) → still return `200 {"status":"queued"}`. The item is safely spooled, and a worker retries it with backoff: 1 min, 5 min, 15 min, 1 h, then every 6 h, for up to 3 days. After that, alert.
   - Permanent failure (PostgREST `4xx` other than `401/403/429`, for example a missing phone or email, or `intake_settings` not configured) → move it to dead-letter, alert, and return `422`. The failure then shows up in OpnForms' integration event log.
   - `401/403` from Supabase → configuration error (wrong key). Keep the item spooled, retry, and alert right away.
3. Retrying is always safe, because of the idempotency key in §4.

## 6. Configuration

Environment variables on the VPS. Keep them out of git.

| Variable | Example | Notes |
|---|---|---|
| `SUPABASE_URL` | `https://xxxx.supabase.co` | |
| `SUPABASE_SERVICE_ROLE_KEY` | `eyJ…` / `sb_secret_…` | Bypasses all row security. Keep it only on the VPS: never in the app, logs or git. |
| `OPNFORMS_WEBHOOK_SECRET` | 32+ random characters | Same value as in the OpnForms integration. |
| `FORM_ORGS` | `{"medical-practice-form":"<organization uuid>"}` | Allow-list from form slug (or id) to LeadMate organization. |
| `SPOOL_PATH` | `/var/lib/leadmate-intake/spool.db` | |
| `ALERT_WEBHOOK` | Slack/Telegram URL | Dead-letters and auth errors. |

Everything else lives in the database, and admins edit it in the app under Settings → Website form & WhatsApp.

> **Being replaced.** The `initial_*` columns below are superseded by the `form_lead_created` automation and synced templates. See [`docs/whatsapp-templates-campaigns.md`](../whatsapp-templates-campaigns.md) §4.5 and §4.11. They keep working until migration 11 removes them.

| `intake_settings` column | Meaning |
|---|---|
| `default_assignee_id` | Who gets new form leads and their first call |
| `system_user_id` | A `users` row with `is_system = true`, named e.g. "Website form", shown as the author of form entries |
| `follow_up_days` | First call due today + N days (0–30). The old spec used 1. |
| `default_country_code` | For numbers typed without a country code (default `91`) |
| `initial_message_enabled` | Master switch for the automatic first WhatsApp |
| `initial_template_name` | The Meta-approved template name. **NULL = queue nothing.** |
| `initial_template_language` | e.g. `en`, `en_US` (must match the approved template) |
| `initial_template_params` | Body variables `{{1}}`, `{{2}}`… in order. Allowed values: `first_name`, `name`, `contact_name`, `practice_name`, `interest`, or any `lead` / `form_data` key. Default `["first_name"]`. A missing value is sent as "Doctor". |

The sending window (used by campaigns and late retries, not the first message) comes from `whatsapp_send_preferences`. The default is 18:00–20:00 `Asia/Kolkata`; `allowed_days` is optional, with 0 = Sunday.

## 7. Contract with the existing WhatsApp sender

> **Extended.** Rows queued after migration 10 can carry `template_id` instead of `content.template`. The sender must render them through `render_whatsapp_message` first. The full contract is §3 of [`docs/whatsapp-templates-campaigns.md`](../whatsapp-templates-campaigns.md). The steps below remain correct for legacy rows (`template_id is null`).

The intake service never talks to the BSP. It only inserts rows that the existing sender picks up. **The sender must:**

1. **Select** rows `where status = 'scheduled' and scheduled_at <= now() order by scheduled_at`.
2. **Claim each row before sending,** so a message that a salesperson cancelled in the app is never sent and two runs never double-send:
   ```sql
   update whatsapp_messages set status = 'pending'
   where id = $1 and status = 'scheduled'
   returning *;        -- 0 rows → skip it (cancelled or already claimed)
   ```
3. **Send.** `content.template` is already a Meta Cloud API `template` object:
   ```json
   { "template": { "name": "leadmate_welcome", "language": { "code": "en" },
                   "components": [ { "type": "body",
                                     "parameters": [ { "type": "text", "text": "Rajesh" } ] } ] } }
   ```
   The Cloud API request is therefore `{"messaging_product":"whatsapp","to": recipient_phone,"type":"template","template": content.template}`. If the BSP uses a different shape, convert it here (Q2).
   - `recipient_phone` is E.164 with a `+`, e.g. `+919876543210`. Strip the `+` if the BSP wants digits only.
4. **Record the result:**
   - On success: `status='sent', whatsapp_message_id=<wamid>, sent_at=now()`.
   - On failure: `status='failed', error_code, error_message, failed_at=now()`. The existing trigger sets `next_retry_at`.
   - The app shows these statuses on the lead's profile in real time. The existing BSP status webhook should keep setting `delivered`, `read` and `failed`.
5. **Run often.** First messages are due the moment the form arrives, and campaigns inside the org's window (default 6–8 PM IST). The sender runs every 60 s and sends whatever is due at that moment.

Rows with `purpose = 'initial_outreach'` are the automatic first messages. The app treats all other rows the same way.

## 8. Logging and privacy

- Log the idempotency key, form slug, result status, `lead_id` and latency.
- **Don't log** phone numbers, emails or names. The raw body is already stored in `form_submissions.payload`, which only org admins can read.
- Run a health endpoint (`GET /healthz`) and alert on spool depth or age.

## 9. Acceptance tests

Run these against a staging Supabase project with `09_production_rewrite.sql` applied and `intake_settings` filled in.

| # | Do | Expect |
|---|---|---|
| 1 | Valid signed submission | `200 created`. The lead appears in the app's People list within ~1 s, a call task shows in Today, and a `whatsapp_messages` row is `scheduled` for the next 6 PM IST (or now, if inside the window). |
| 2 | Same request again | `200 replayed`. Nothing new in the DB. |
| 3 | New submission, same phone written differently (`09876543210`, `+91 98765-43210`) | `200 duplicate`, same `lead_id`, no second WhatsApp row. |
| 4 | Bad or missing `X-Webhook-Signature` | `401`. Nothing stored. |
| 5 | Unknown `form_slug` | `404`. |
| 6 | Supabase unreachable (wrong URL) | `200 queued`. The item is delivered by the worker once fixed. |
| 7 | `initial_template_name` set to NULL | Lead and task are created, `message_id: null`. |
| 8 | The lead is `do-not-call` and submits again | Interaction logged. No call task, no WhatsApp. |

Signing a test request by hand:

```bash
body='{"form_id":1,"form_slug":"medical-practice-form","submission_id":42,"data":{"b3521bc0-5771-431e-9d9c-a874c98a35ed":{"value":"ABC Medical Clinic","name":"Practice name","type":"text"},"f80371d0-132f-4faf-b548-9d553d1c0c02":{"value":"Dr. Rajesh Kumar","name":"Contact name","type":"text"},"d0a7b88a-cab1-4b4b-853b-15fa84833331":{"value":"+91 98765 43210","name":"Contact phone","type":"phone_number"}}}'
sig="sha256=$(printf '%s' "$body" | openssl dgst -sha256 -hmac "$OPNFORMS_WEBHOOK_SECRET" -hex | awk '{print $NF}')"
curl -sS https://<vps-host>/webhooks/opnforms -H 'Content-Type: application/json' \
     -H "X-Webhook-Signature: $sig" --data-binary "$body"
```

## 10. Open questions

| # | Question | Default if nobody answers |
|---|---|---|
| Q1 | Which approved Meta template is the first message, in which language, and what are its body variables? | Nothing is sent until an admin fills in `initial_template_name`. |
| Q2 | Does the BSP accept the Meta Cloud API `template` object as-is? If not, what is its format? | The sender converts it (§7.3). |
| Q3 | Should the lead's name be the **practice** or the **contact person**? The old spec uses the practice; call scripts say "Hi {name}". | Practice name, per the existing mapping. To switch, send `name = contact_name`. |
| Q4 | Does the existing sender already skip `cancelled` rows and claim rows as in §7.2? | It must, before the app's "Cancel auto message" button goes live. |
| Q5 | How is the phone field formatted in the payload, with or without a country code? | Either works; the DB normalizes it. |
