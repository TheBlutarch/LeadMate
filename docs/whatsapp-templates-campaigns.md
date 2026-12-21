# WhatsApp templates, automations and campaigns — LeadMate handover

**Audience:** LeadMate team (Supabase SQL in `supabase/sql`, Flutter app in `lib/`).
**Branch:** `production-rewrite`.
**Companion document:** `medcortico_business/docs/leadmate-whatsapp.md` (backend team). Section 3, *Shared contract*, is identical in both documents. Change it in both places or in neither.
**Adjusted 2026-12-21** for setup work that wasn't committed when this plan was written: the intake setup script `supabase/sql/tools/setup_form_intake.sql`, the rewritten `docs/production-setup.md` §3, and the status note in `docs/backend/opnforms-intake-service.md`. See §4.5 (data step), §4.12, §4.13, §6.1 (tests 25–26) and §7 (step 0). Section 3 is unchanged.
**Adjusted 2026-12-21 (review against the backend code):** D11 and §5.1/§5.8 (WhatsApp replies are not conversations), §4.9/§4.11 (who the STOP status change is credited to), §4.6 (values are cleaned before sending), §7 (the backend sender isn't in production yet). Tests 27–29 in §6.1. Section 3 is unchanged.

---

## 0. Summary

Today the automatic WhatsApp welcome is configured with three free-text fields (template name, language, comma-separated "body variables"). The values are looked up as lead fields, numbered parameters only are sent, and every empty value becomes "Doctor". This cannot send MedCortico's real templates, which use **named** variables such as `{{teammate_name}}` and `{{price}}`.

After this change:

1. **Templates are synced from WhatsApp (PinBot).** Nobody types a template name, language or variable name again.
2. **Variables are detected from each template's approved text** (body, header, URL button, coupon button).
3. **The variable's name in the approved template decides how it's filled. This is a hard rule (D10):**
   - **Name ends in `_auto`** (e.g. `{{teammate_name_auto}}`): filled automatically from LeadMate data at send time. The name must be one of the fixed auto fields (§4.1).
   - **Any other name** (e.g. `{{teammate_name}}`, `{{price}}`, `{{1}}`): **always** typed by a person, with an optional default set by an admin (e.g. `price` = `4,999`). Never filled automatically, even when it looks like an auto field.

   No admin setting or dropdown can change this, so already-approved templates behave exactly as written.
4. **The first message to website-form leads is an automation rule** ("when a website-form lead arrives → send template X"). The rule table is general, but the app exposes only this one rule for now.
5. **Campaigns:** any member can pick an approved template, choose leads assigned to them, type the non-auto values and schedule the send. Admins can choose any lead.
6. **Replies:** a reply is logged on the lead's profile and creates a "WhatsApp reply" task for the assigned teammate. A reply of `STOP` marks the lead **Do not call** and cancels its scheduled messages.

The people using LeadMate only ever provide **recipients** and **non-auto values**. Everything else is automatic.

### 0.1 Decisions (made with the product owner)

| # | Decision |
|---|---|
| D1 | Auto values come from a fixed list the system can fill (§4.1). They are never typed free-form. |
| D2 | Template names, languages and variable names come from the WhatsApp sync. |
| D3 | Any member can run campaigns for **leads assigned to them**. Admins can run campaigns for any lead. |
| D4 | A campaign's recipient list is **frozen when it is scheduled**. At send time a lead is still skipped if it became **Do not call** (e.g. replied STOP). |
| D5 | **No frequency limits** per lead. A lead receives at most one message per campaign. |
| D6 | Automations: build the general rule table now, expose only the "website-form lead → template" rule in the app. |
| D7 | Replies are logged on the lead and create a "WhatsApp reply" task for the assigned teammate. |
| D8 | A reply of `STOP` (see §4.9 for the exact rule) sets the lead's status to `do-not-call`. |
| D9 | Named variables work through PinBot (tested by the product owner), even though PinBot's PDF only shows numbered ones. Both are supported. |
| D10 | **Hard rule:** a variable is filled automatically **if and only if** its name in the approved template ends in `_auto`. No name-matching (`{{teammate_name}}` is **not** treated as `teammate_name_auto`), and no admin override in either direction. Older approved templates without `_auto` names are entirely typed in. |
| D11 | WhatsApp replies and opt-outs are **not conversations**. A website-form lead who replies to the welcome before anyone has called still gets a first call that starts with the call-type picker (Booked Call first), the same as a form submission (§5.1, §5.8). |
| D12 | The system user (`users.is_system`) is named **"MedCortico Bot"** (was "Website form"): it is credited with form leads, WhatsApp replies and opt-outs. Migration 10 renames it; `setup_form_intake.sql` and the demo data use the new name. |
| D11 | A WhatsApp reply or opt-out is **not a conversation**, just like a website-form submission. A lead who replied to the welcome but was never called still gets a first call: the call-type picker opens with Booked Call first, not Follow-up Call (§5.8). |

### 0.2 Assumptions made in this document

These were not explicitly decided. Each one is easy to change before implementation starts. Raise it with the product owner if you disagree.

| # | Assumption |
|---|---|
| A1 | All members can **see** all campaigns of the organization. Only the creator or an admin can cancel one. |
| A2 | A reply does not change the lead's status (except STOP). The teammate decides what to do from the reply task. |
| A3 | A reply without WhatsApp's "reply-to" context is credited to the latest message sent to that lead in the last **7 days**. |
| A4 | Templates that are not LeadMate's (e.g. the patient booking confirmations on the same number) are hidden by an admin with a **Hide from LeadMate** switch. |
| A5 | If a template is **paused** by WhatsApp, its queued messages wait and are re-checked every hour. They fail after 7 days of waiting. |
| A6 | The fill rules live in one database function. The backend calls it at the moment it sends, and the app calls the same function for previews, so a preview always matches the real message. |
| A7 | Campaigns use the People view's selection, with a **Campaigns** button in the People header. No new bottom-navigation tab. |

---

## 1. Glossary

| Term | Meaning |
|---|---|
| **Template** | A message template approved by WhatsApp (Meta) in MedCortico's WhatsApp Business Account. Its text lives at Meta. LeadMate keeps a synced copy in `whatsapp_templates`. |
| **Slot** | One place in a template that needs a value: a body variable (`{{teammate_name}}` or `{{1}}`), a header text variable, a header image/video/document link, a URL-button suffix, or a coupon code. |
| **Slot key** | The slot's unique name within its template. Body: the variable name (`teammate_name`, or `1`, `2` for numbered templates). Header text: `header.<name>`. Header media: `header.media`. Buttons: `button.<index>` (0-based position among the template's buttons). |
| **Named / positional template** | Named: variables have names (`{{price}}`). Positional: variables are numbers (`{{1}}`). Meta does not allow mixing. |
| **Auto field** | A value the system fills from LeadMate data when the message is sent. Its key ends in `_auto` and is listed in `whatsapp_auto_fields` (§4.1). A template uses it by naming a variable **exactly** that key, e.g. `{{teammate_name_auto}}`. |
| **Auto slot / manual slot** | Auto slot: a named text variable whose name ends in `_auto`. Manual slot: every other slot (other names, numbered variables, media links, button suffixes, coupon codes). Fixed by the template; nobody can change it. |
| **Variable settings** | Per template: the admin's optional **default value** for each manual slot. |
| **Variable values** | The manual values for one send: typed in the first-message settings (automation) or in the campaign wizard. |
| **Automation** | A rule: trigger → template + variable values. Only trigger in this release: `form_lead_created`. |
| **Campaign** | A one-off send of one template to a chosen set of leads at a chosen time. |
| **Render** | Turning a queued message into the exact WhatsApp `template` object, with auto fields filled. Done by `render_whatsapp_message` at send time. |

---

## 2. How it works end to end

### 2.1 Examples used throughout

**A new template written for auto filling**, `opd_offer` (language `en`):

```
Hi! I'm {{teammate_name_auto}} from MedCortico. Our Online OPD setup is available at ₹{{price}}/month.
Reply YES to get started or STOP to opt out.
```

After sync, it has two slots:
- `teammate_name_auto` ends in `_auto` and is a known auto field, so it's an **auto slot**. It's filled at send time with the assigned teammate's name.
- `price` doesn't end in `_auto`, so it's a **manual slot**. The admin may set a default (`4,999`), and whoever sends can change it.

**An older approved template**, `opd_offer_v1`:

```
Hi! I'm {{teammate_name}} from MedCortico. Our Online OPD setup is available at ₹{{price}}/month.
```

Both `teammate_name` and `price` are **manual slots**. `teammate_name` is **not** filled automatically, even though `teammate_name_auto` exists (D10). The person sending types both values, or the admin sets defaults (e.g. `teammate_name` = `Rahul`).

**A template using an unknown auto name**, e.g. `{{clinic_city_auto}}`, is marked **not supported** ("`{{clinic_city_auto}}` is not a value LeadMate can fill"). It can't be sent until the field is added to §4.1 or the template is changed. It's never quietly treated as a typed value.

### 2.2 Flows

```
┌───────────── Template sync ─────────────┐
Backend (every 6 h, on "Sync now", after a template event)
  → PinBot GET /{waba}/message_templates
  → sync_whatsapp_templates(org, list)           [LeadMate DB]
      upserts whatsapp_templates, derives slots (auto = name ends in _auto)

┌───────────── First message (automation) ─────────────┐
Website form → backend → ingest_form_lead()           [LeadMate DB]
  → reads whatsapp_automations (trigger form_lead_created)
  → inserts whatsapp_messages row: template_id, automation_id, variable_values, scheduled_at = now() (+ delay; not held for the sending window)

┌───────────── Campaign ─────────────┐
App wizard → queue_whatsapp_campaign(...)              [LeadMate DB]
  → inserts whatsapp_campaigns row + one whatsapp_messages row per eligible lead

┌───────────── Sending ─────────────┐
Backend sender (every 60 s) → claims due row → render_whatsapp_message(id)   [LeadMate DB]
  → fills auto fields from the lead NOW → returns the WhatsApp template object
  → backend sends via PinBot → stores result + exact values sent (rendered)

┌───────────── Callbacks ─────────────┐
PinBot → backend webhook
  statuses        → existing handling (sent/delivered/read/failed)
  inbound message → record_whatsapp_inbound(org, msg)    [LeadMate DB]
                      reply → interaction + "WhatsApp reply" task
                      STOP  → lead do-not-call + cancel scheduled messages
                      unknown number (e.g. a patient) → nothing stored
  template event  → apply_whatsapp_template_event(...)   [LeadMate DB]
```

**Principle (same as the website-form intake):** the backend only talks to PinBot and calls database functions. Every business rule, such as how values are filled, who gets messages and what a reply does, lives in LeadMate's SQL. That SQL is owned by the LeadMate team.

---

## 3. Shared contract: LeadMate database ⇄ backend

> **Identical in both handover documents.** If this section changes, change it in `LeadMate/docs/whatsapp-templates-campaigns.md` and `medcortico_business/docs/leadmate-whatsapp.md` together.

### 3.1 Ownership

| Concern | Owner |
|---|---|
| PinBot API calls (send, list templates, user details), callback parsing, background loops | Backend (`medcortico_business`) |
| What a template's slots are, how auto fields are filled, who receives messages, what a reply or STOP does to a lead | LeadMate database (SQL in the LeadMate repo) |
| Screens | LeadMate app |

The backend never writes `leads`, `tasks` or `interactions` directly. It calls the functions below with the service-role key.

**The `_auto` rule (hard requirement).** A template variable is filled automatically **if and only if** its name in the approved template ends in `_auto`, e.g. `{{teammate_name_auto}}`. Every other variable (`{{teammate_name}}`, `{{price}}`, `{{1}}`, media links, button suffixes) is filled **only** with a value a person entered. Nothing matches names, and no setting overrides this. An `_auto` name that isn't in the auto-field list makes the template unsupported, so it can't be sent. C1 applies the rule when it derives slots, and C4 follows it when it fills them. The backend never decides this itself.

### 3.2 Organization scope

There is one sending WhatsApp number and one LeadMate organization: `LEADMATE_TARGET_ORG_ID`. Every function below takes that organization's id.

### 3.3 Functions the backend calls (granted to `service_role` only)

#### C1. `sync_whatsapp_templates(p_organization_id uuid, p_templates jsonb) returns jsonb`

- **Input:** `p_templates` is a JSON **array** made of every element of `data` from PinBot `GET /v3/{waba_id}/message_templates`, all pages concatenated, **unmodified**. Each element has at least `id`, `name`, `language`, `status`, `category` and `components`. It may also have `parameter_format` and `rejected_reason`.
- **Behaviour:** upserts `whatsapp_templates` by `(organization_id, name, language)`. Templates missing from the list get `removed_at = now()`. Slots are derived (LeadMate doc §4.3), applying the `_auto` rule (§3.1). Existing defaults in `variable_settings` and `hidden` are never overwritten.
- **Output:** `{"added": 2, "updated": 5, "removed": 0, "unsupported": 1}`
- **Errors:** SQLSTATE `22023` if `p_templates` is not an array.
- **Rule for the caller:** never call C1 after a failed or partial PinBot fetch. An array missing templates marks them removed. Only call it with `[]` when PinBot answered 200 with an empty `data`.

#### C2. `apply_whatsapp_template_event(p_organization_id uuid, p_field text, p_value jsonb) returns jsonb`

- **Input:** `p_field` is the callback's `change.field`, either `message_template_status_update` or `template_category_update`. `p_value` is `change.value`, unmodified.
- **Behaviour:** updates the template's status or category, stores the event in `whatsapp_webhook_events` (`event_type = 'template_update'`), and creates a sync request (§3.4) if none is pending.
- **Output:** `{"matched": true, "sync_requested": true}`. `matched` is false when no template has that id or name/language. That's not an error.

#### C3. `record_whatsapp_inbound(p_organization_id uuid, p_message jsonb) returns jsonb`

- **Input:** one object per element of `change.value.messages[]`, built by the backend:

  ```json
  {
    "wamid": "wamid.HBgM…",            // messages[i].id (PinBot's sample spells it "Id": accept both)
    "from": "919812345678",            // messages[i].from, digits only
    "timestamp": "2026-12-20T13:20:25Z", // messages[i].timestamp (unix seconds) as ISO-8601 UTC
    "type": "text",                    // messages[i].type
    "text": "Yes please call me",      // see rules below; null when there is no text
    "button_payload": null,            // button.payload, or interactive.button_reply.id; else null
    "context_wamid": "wamid.HBgN…"     // messages[i].context.id; else null
  }
  ```

  `text` rules: `type=text` → `text.body`; `type=button` → `button.text`; `type=interactive` → `interactive.button_reply.title`, else `interactive.list_reply.title`; any other type → `null`.

  The backend does **not** send `type` values `system`, `reaction` or `unknown`. It skips them.
- **Output:** `{"result": "unmatched" | "duplicate" | "reply" | "opt_out", "lead_id": "<uuid or null>"}`
  - `unmatched`: no lead in the organization has this number. **Nothing is stored.** This covers patients replying to booking confirmations.
  - `duplicate`: this `wamid` was already processed. Nothing changes.
  - `reply` / `opt_out`: processed (LeadMate doc §4.9).

#### C4. `render_whatsapp_message(p_message_id uuid) returns jsonb`

Called by the sender **after** claiming a row whose `template_id` is not null. It fills every slot: `_auto` slots from the lead as it is **now**, all others from the values stored on the message. It returns one of:

```json
{ "ok": true,
  "template": { "name": "opd_offer", "language": { "code": "en" },
                "components": [ { "type": "body", "parameters": [
                    { "type": "text", "parameter_name": "teammate_name_auto", "text": "Rahul Sharma" },
                    { "type": "text", "parameter_name": "price", "text": "4,999" } ] } ] },
  "values": { "teammate_name_auto": "Rahul Sharma", "price": "4,999" },
  "preview_text": "Hi! I'm Rahul Sharma from MedCortico. Our Online OPD setup is available at ₹4,999/month. …" }
```
```json
{ "ok": false, "hold": true,  "error": "Template opd_offer is paused by WhatsApp" }
```
```json
{ "ok": false, "hold": false, "error": "No value for {{specialty}} (Lead's specialty) for this lead" }
```

`template` is ready to send as the Cloud API `template` object. Positional templates have no `parameter_name`, and their parameters are in number order. Header and button components are included when the template has those slots.

### 3.4 Tables the backend reads and writes directly

**`whatsapp_messages`**: existing columns, plus:

| Column | Type | Backend use |
|---|---|---|
| `template_id` | uuid null | **Read.** Not null = new-format row: call C4. Null = legacy row: send `content.template` exactly as today. |
| `rendered` | jsonb null | **Write** when the send attempt is made: `{"template": <object sent>, "values": <C4 values>, "rendered_at": "<ISO>"}` |
| `campaign_id`, `automation_id`, `variable_values`, `replied_at` | | Not used by the backend. |

Row selection, claiming, retries and stuck-row recovery are unchanged. New-format rows have `message_type = 'template'` and `content = null`.

**`whatsapp_sync_requests`**: the queue of template syncs.

| Column | Backend use |
|---|---|
| `id`, `organization_id`, `reason` (`manual` / `template_event` / `scheduled`), `requested_at` | Read |
| `started_at` | Write when a sync starts |
| `completed_at`, `result` (C1 output), `error` (text) | Write when a sync ends (`error` set and `result` null on failure) |

At most one row per organization has `completed_at is null` (unique partial index). The backend inserts `reason = 'scheduled'` rows itself, with `on conflict do nothing`. A row whose `started_at` is more than 15 minutes old and `completed_at` is null is treated as pending again.

**`whatsapp_templates`**: the backend only reads `status` (to decide whether to sync hourly while a template is `PAUSED`). All writes go through C1 and C2.

### 3.5 Lifecycle of a new-format message

```
scheduled ──claim──▶ pending ──C4──┬─ ok    ──send──▶ sent (+rendered) ──callbacks──▶ delivered ▶ read
                                   │                └─▶ failed (+rendered), existing retry rules
                                   ├─ hold  ──▶ scheduled, scheduled_at = now()+1 h (retry not used);
                                   │            if created_at is older than 7 days ▶ failed (no retry)
                                   └─ error ──▶ failed, retries used up, error_message = C4 error
A retry of a failed new-format row calls C4 again, so values are re-filled.
```

### 3.6 Privacy

- Inbound messages from numbers that don't belong to a lead are not stored anywhere (C3 returns `unmatched`).
- Never log phone numbers or message text. Log ids and counts only.

---

## 4. Database changes (LeadMate team)

New migration: **`supabase/sql/10_whatsapp_templates_campaigns.sql`**. Same conventions as `09_production_rewrite.sql`: one transaction, safe to re-run, `set search_path = public, pg_temp` on every function, explicit `revoke`/`grant`.

A later cleanup migration, **`11_whatsapp_legacy_cleanup.sql`**, is described in §4.12.

### 4.1 `whatsapp_auto_fields`: the list of auto fields

```sql
create table if not exists public.whatsapp_auto_fields (
  key         text primary key check (key ~ '^[a-z0-9_]+_auto$'),
  label       text not null,        -- shown in the picker
  description text not null,        -- shown under the picker: where the value comes from + fallback
  sort        integer not null
);
alter table public.whatsapp_auto_fields enable row level security;
create policy wa_auto_fields_select on public.whatsapp_auto_fields for select to authenticated using (true);
grant select on public.whatsapp_auto_fields to authenticated;
```

Seeded by the migration (upsert). The fill logic for each key is in `build_whatsapp_template` (§4.6). **Adding a field means one migration that adds the row and the matching branch.** The backend doesn't need a change.

**How a template uses a field:** the variable in the approved template is named **exactly** the key, e.g. `{{teammate_name_auto}}`, `{{first_name_auto}}`. Only named variables can be auto (a numbered `{{1}}` has no name). Variables without the `_auto` ending are never filled from this table, whatever they are called (D10).

| `key` | `label` | Value | If empty |
|---|---|---|---|
| `first_name_auto` | Lead's first name | First word of `form_data->>'contact_name'`, else of `leads.name`. A leading `Dr`, `Dr.`, `Mr`, `Mrs`, `Ms` (any case) is removed first. Same as today's `first_name`. | `Doctor` |
| `lead_name_auto` | Lead's name | `leads.name`. `Unnamed lead` / `Unnamed` count as empty. | `Doctor` |
| `contact_name_auto` | Contact person's name | `form_data->>'contact_name'`, else `leads.name` | `Doctor` |
| `practice_name_auto` | Practice name | `form_data->>'practice_name'`, else `leads.name` | `your clinic` |
| `specialty_auto` | Specialty | `leads.specialty` | **fails** |
| `location_auto` | City / location | `leads.location` | **fails** |
| `interest_auto` | Interested in | `leads.interest` | `Online OPD` |
| `teammate_name_auto` | Teammate's name | `users.full_name` of `leads.assigned_to` | organization name |
| `teammate_first_name_auto` | Teammate's first name | First word of the above | organization name |
| `sender_name_auto` | Sender's name | Campaign message: `full_name` of `whatsapp_campaigns.created_by`. Any other message: same as `teammate_name_auto`. | organization name |
| `org_name_auto` | Organization name | `organizations.name` | (never empty) |

"Fails" means the message fails with `No value for {{<slot>}} (<label>) for this lead`. The campaign review step (§5.6) shows how many leads would fail this way and skips them.

### 4.2 `whatsapp_templates`: synced catalog + LeadMate settings

```sql
create table if not exists public.whatsapp_templates (
  id                    uuid primary key default gen_random_uuid(),
  organization_id       uuid not null references public.organizations(id) on delete cascade,
  -- from WhatsApp (written only by sync_whatsapp_templates / apply_whatsapp_template_event)
  provider_template_id  text not null,
  name                  text not null,
  language              text not null,
  category              text,                    -- MARKETING | UTILITY | AUTHENTICATION (as received)
  status                text not null,           -- APPROVED | PENDING | REJECTED | PAUSED | DISABLED | PENDING_DELETION | DELETED | IN_APPEAL | LIMIT_EXCEEDED … (as received, upper-case)
  status_reason         text,                    -- rejection reason / pause description
  flagged_disable_date  text,                    -- set by a FLAGGED event: WhatsApp plans to disable it
  parameter_format      text not null check (parameter_format in ('named','positional','none')),
  components            jsonb not null,          -- verbatim from WhatsApp
  slots                 jsonb not null default '[]'::jsonb,  -- derived, see §4.3
  supported             boolean not null default true,
  unsupported_reason    text,
  removed_at            timestamptz,             -- no longer returned by WhatsApp
  synced_at             timestamptz not null default now(),
  -- LeadMate's own settings (admins)
  variable_settings     jsonb not null default '{}'::jsonb,  -- defaults for manual slots only, see §4.4
  hidden                boolean not null default false,       -- "Hide from LeadMate"
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now(),
  unique (organization_id, name, language)
);
create index if not exists idx_wa_templates_org on public.whatsapp_templates (organization_id, name);
-- updated_at trigger: update_updated_at_column(), like the other tables
```

A template is **sendable** when `status = 'APPROVED' and supported and removed_at is null and not hidden`.

### 4.3 Slot derivation (inside `sync_whatsapp_templates`)

For each template, walk `components` (match `type` case-insensitively). Placeholders are found with `\{\{\s*([A-Za-z0-9_]+)\s*\}\}`, in order of first appearance, without repeats.

| Component | Slots |
|---|---|
| `HEADER`, `format = TEXT` | One slot per placeholder in `text`: key `header.<name>`, `component: "header"`, `kind: "text"`, `param: "<name>"`. |
| `HEADER`, `format` = `IMAGE` / `VIDEO` / `DOCUMENT` | One slot: key `header.media`, `component: "header"`, `kind: "image"` / `"video"` / `"document"`. |
| `HEADER`, `format = LOCATION` | Template **unsupported**: "Location headers are not supported". |
| `BODY` | One slot per placeholder in `text`: key = the placeholder (`teammate_name`, `1`…), `component: "body"`, `kind: "text"`. |
| `FOOTER` | None. |
| `BUTTONS` | For each button at 0-based position `i`: `URL` whose `url` contains `{{` → key `button.<i>`, `component: "button"`, `kind: "url_suffix"`, `index: i`. `COPY_CODE` → key `button.<i>`, `kind: "coupon_code"`, `index: i`. `QUICK_REPLY`, `PHONE_NUMBER` → none. Any other button type → template **unsupported**: "`<TYPE>` buttons are not supported". |
| Any other component (`LIMITED_TIME_OFFER`, `CAROUSEL`, …) | Template **unsupported**: "`<TYPE>` is not supported". |
| `category = AUTHENTICATION` | Template **unsupported**: "Authentication templates are not supported". |

**Auto or manual: the `_auto` rule (D10).** Every slot gets `fill`:
- `fill: "auto"` **if and only if** the slot's `kind` is `text`, its component is `body` or `header`, and its `param` ends in `_auto`. It also gets `auto_field: <param>`.
  - If that `param` is **not** a key in `whatsapp_auto_fields`, the template is **unsupported**: "`{{<param>}}` is not a value LeadMate can fill".
- `fill: "manual"` for **every other slot**: names without `_auto` (even `teammate_name`), numbered variables, media headers, URL-button suffixes and coupon codes.

There's no name-matching and no admin override. `fill` comes from the approved template alone.

Slot object stored in `slots`, in the order header → body → buttons:

```json
{ "key": "teammate_name_auto", "component": "body", "kind": "text", "param": "teammate_name_auto", "fill": "auto", "auto_field": "teammate_name_auto" }
{ "key": "price", "component": "body", "kind": "text", "param": "price", "fill": "manual", "example": "4999" }
{ "key": "teammate_name", "component": "body", "kind": "text", "param": "teammate_name", "fill": "manual" }
{ "key": "header.media", "component": "header", "kind": "image", "fill": "manual" }
{ "key": "button.1", "component": "button", "kind": "url_suffix", "index": 1, "fill": "manual", "example": "offer-123" }
```

- `param` is the placeholder text: the variable name, or the number for positional templates.
- `example` is taken from the component's `example` when present: `body_text[0][n]`, `body_text_named_params[].example`, `header_text[0]`, or the button's `example[0]`. Otherwise it's omitted.
- `parameter_format` is the template's `parameter_format` (lower-cased) when WhatsApp sends one. Otherwise it's `positional` if every header/body placeholder is digits, `named` if any isn't, and `none` if there are none.

**`variable_settings` reconciliation on sync:** a new manual slot gets `{"default": null}`. Entries for slots that no longer exist, or that are no longer manual, are removed. Entries for manual slots that still exist are never changed by sync.

### 4.4 `variable_settings` format and validation

It holds **only** the admin's optional default for each **manual** slot. Auto slots have no entry: there's nothing to configure.

```json
{
  "price":         { "default": "4,999" },
  "teammate_name": { "default": null },
  "header.media":  { "default": "https://www.medcortico.com/offer.jpg" }
}
```

Enforced by a `BEFORE UPDATE OF variable_settings` trigger, which raises `22023` with a readable message:

1. The keys are exactly the template's manual slot keys. An auto slot key → "`{{teammate_name_auto}}` is filled automatically and has no default".
2. `default` is a string or null.
3. A default must not end in `_auto`: "Values can't end in `_auto`. Whether a variable is filled automatically depends only on its name in the approved template." This keeps a typed value from looking like an auto field.
4. For media slots, a non-null default must start with `https://`.

### 4.5 `whatsapp_automations`: rules (only `form_lead_created` exposed)

```sql
create table if not exists public.whatsapp_automations (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations(id) on delete cascade,
  trigger          text not null check (trigger in ('form_lead_created')),  -- more triggers later (§8)
  conditions       jsonb not null default '{}'::jsonb check (conditions = '{}'::jsonb), -- reserved, must be {} for now
  template_id      uuid references public.whatsapp_templates(id),           -- null = nothing is sent
  variable_values  jsonb not null default '{}'::jsonb,                      -- manual slot key → value
  delay_minutes    integer not null default 0 check (delay_minutes between 0 and 43200), -- reserved, app sends 0
  enabled          boolean not null default true,
  created_by       uuid references public.users(id),
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);
-- v1: one rule per trigger. Drop this index when several rules per trigger are introduced.
create unique index if not exists whatsapp_automations_one_per_trigger_v1
  on public.whatsapp_automations (organization_id, trigger);
```

`BEFORE INSERT OR UPDATE` validation (raise `22023`), when `template_id` is not null:
- The template belongs to the same organization and is sendable.
- `variable_values` passes `validate_whatsapp_values` (§4.6).

**Migration data step:** for every row in `intake_settings`, insert `(organization_id, 'form_lead_created', template_id = null, enabled = initial_message_enabled)` unless a row exists. Old columns stay until §4.12.

**Organizations set up after migration 10.** Intake is turned on with `supabase/sql/tools/setup_form_intake.sql` (`docs/production-setup.md` §3). If that script runs after migration 10, the data step above has already happened, so no automation row would exist. Two changes cover this:
- `setup_form_intake.sql` also inserts the automation row (§4.13).
- `ingest_form_lead` treats a **missing** automation row exactly like one with `template_id = null`, so it takes the legacy path. Write this out explicitly; don't rely on the fields of an empty `select into` record being null.

### 4.6 Shared internal functions (not granted to anyone)

**`validate_whatsapp_values(p_template public.whatsapp_templates, p_values jsonb) returns jsonb`**

It returns the complete values object, with template defaults filled in, or raises `22023`. Rules:
- The manual slots are those with `fill = 'manual'`.
- Every key in `p_values` is a manual slot key. Extra keys are an error: `"price2" is not a variable of opd_offer`. An auto slot key is an error too: "`{{teammate_name_auto}}` is filled automatically".
- For every manual slot, take `p_values[key]`, else the template default. After trimming it must be non-empty, otherwise raise `Enter a value for {{price}}`. It must not end in `_auto` (same message as §4.4). Media slots must start with `https://`.
- Returns the object with **all** manual keys. This is what gets stored, so later default edits don't change already-saved values.

**`build_whatsapp_template(p_template public.whatsapp_templates, p_values jsonb, p_lead public.leads, p_campaign_creator uuid, p_collect_all boolean) returns jsonb`**

The single fill function, used by C4 and the preview.
- Each slot takes its value according to its `fill`, which is fixed by the template (§4.3):
  - `auto`: the §4.1 logic for `auto_field`, then the fallback.
  - `manual`: `p_values[key]`, else the template's current default.
- A slot still empty after this is an error. `p_collect_all = true` returns every error (preview), `false` stops at the first (C4).
- Builds the Cloud API components:

| Slot kind | Component |
|---|---|
| body `text` | One `{"type":"body","parameters":[…]}`. Named: `{"type":"text","parameter_name":"<param>","text":"<value>"}` in slot order. Positional: `{"type":"text","text":"<value>"}` in numeric order of `param`. |
| header `text` | `{"type":"header","parameters":[{"type":"text",("parameter_name":"<param>",)"text":"<value>"}]}` |
| header media | `{"type":"header","parameters":[{"type":"image","image":{"link":"<value>"}}]}` (likewise `video` / `document`) |
| `url_suffix` | `{"type":"button","sub_type":"url","index":"<i>","parameters":[{"type":"text","text":"<value>"}]}` |
| `coupon_code` | `{"type":"button","sub_type":"copy_code","index":"<i>","parameters":[{"type":"coupon_code","coupon_code":"<value>"}]}` |

- **Cleans every text value** before use, auto and manual alike: `btrim(regexp_replace(v, '\s+', ' ', 'g'))`. Meta rejects newlines, tabs and runs of more than 4 spaces. Cleaning here means `template`, `values` and `preview_text` are exactly what WhatsApp receives (A6), and the backend's own `_clean_param` changes nothing for new-format rows. A value that is empty after cleaning is the usual "Enter a value" / missing-value error, so the backend's `-` substitute never applies. Media links and coupon codes are only trimmed.
- Builds `preview_text`: the header text (if any), a blank line, the body text and the footer text, with placeholders replaced by their values.
- Returns `{"ok":true,"template":{…},"values":{…},"preview_text":"…"}`, or `{"ok":false,"errors":["…"]}`.

### 4.7 C4 `render_whatsapp_message(p_message_id uuid)`: steps

1. Load the message, its template, its lead and (if `campaign_id`) the campaign. If the message has no `template_id` → `{"ok":false,"hold":false,"error":"Not a template message"}`.
2. Template checks, in order:
   - `removed_at` not null → error "Template `<name>` was deleted in WhatsApp".
   - `status = 'PAUSED'` → `{"ok":false,"hold":true,"error":"Template <name> is paused by WhatsApp"}`.
   - `status <> 'APPROVED'` → error "Template `<name>` is `<status>`".
   - not `supported` → error `unsupported_reason`.

   `hidden` does **not** block sending already-queued messages.
3. `build_whatsapp_template(template, message.variable_values, lead, campaign.created_by, false)`. Return its result with `hold: false` added, and `error` set to the first error when not ok.

Security definer, `grant execute … to service_role` only.

### 4.8 Campaigns

```sql
create table if not exists public.whatsapp_campaigns (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations(id) on delete cascade,
  name             text not null check (length(btrim(name)) between 1 and 120),
  template_id      uuid not null references public.whatsapp_templates(id),
  variable_values  jsonb not null,        -- complete manual values (validate_whatsapp_values output)
  audience         jsonb not null,        -- {"filters": <as shown in the app, for the record>, "lead_ids": [...]}
  send_mode        text not null check (send_mode in ('at_time','next_window')),
  send_at          timestamptz not null,
  skipped          jsonb not null default '{}'::jsonb,  -- {"no_phone": 2, "do_not_call": 1, "missing_value": 3}
  created_by       uuid not null references public.users(id),
  created_at       timestamptz not null default now(),
  cancelled_at     timestamptz,
  cancelled_by     uuid references public.users(id)
);
create index if not exists idx_wa_campaigns_org on public.whatsapp_campaigns (organization_id, created_at desc);
```

**`queue_whatsapp_campaign(p_campaign jsonb) returns jsonb`**: security definer, granted to `authenticated`.

Input:
```json
{ "name": "December OPD offer",
  "template_id": "<uuid>",
  "variable_values": { "price": "4,999" },
  "lead_ids": ["<uuid>", "..."],
  "filters": { "status": "follow-up" },
  "send_mode": "next_window",             // or "at_time"
  "send_at": "2026-12-22T12:30:00Z",      // required when send_mode = at_time
  "dry_run": true }
```

Steps:
1. The caller is an active member (`current_org_id()` not null). Otherwise `42501`.
2. The template is in the caller's org and sendable. Otherwise `22023` "Pick an approved template".
3. `v_values := validate_whatsapp_values(template, variable_values)`.
4. `lead_ids`: duplicates removed. Every lead must be in the caller's org, and when the caller is **not** an admin, `assigned_to = auth.uid()`. If any isn't → `42501` "You can only message leads assigned to you". `lead_ids` must not be empty (`22023`).
5. Send time:
   - `next_window` → `get_next_optimal_send_time(org, now())`.
   - `at_time` → `send_at`, which must be between `now() - 1 minute` and `now() + 90 days` (`22023`). An `at_time` send ignores the sending window, because the user picked that time on purpose.
6. For each lead, in this order of skip reasons:
   - `normalize_phone(phone)` is null → `no_phone`
   - `status = 'do-not-call'` → `do_not_call`
   - `build_whatsapp_template(template, v_values, lead, auth.uid(), true)` not ok → `missing_value`
   - otherwise eligible.
7. `dry_run = true` → return without writing:
   ```json
   { "will_send": 46, "skipped": {"no_phone": 3, "do_not_call": 1, "missing_value": 0},
     "send_at": "2026-12-22T12:30:00Z",
     "previews": [ {"lead_id": "…", "lead_name": "Dr. Priya Rao", "text": "Hi! I'm Rahul …"} ] }   // up to 3 eligible leads
   ```
8. `dry_run = false` and `will_send = 0` → `22023` "None of the selected leads can be messaged".
9. Otherwise insert the campaign (`created_by = auth.uid()`, `skipped`), then one `whatsapp_messages` row per eligible lead:
   - `organization_id`, `lead_id`, `user_id = auth.uid()`, `recipient_phone = normalize_phone(lead.phone)`
   - `message_type = 'template'`, `template_name = template.name`, `template_id`, `campaign_id`
   - `variable_values = v_values`, `content = null`, `status = 'scheduled'`, `scheduled_at = send time`, `purpose = 'campaign'`

   Return the dry-run object plus `"campaign_id"`.

Unique index: `create unique index if not exists whatsapp_messages_campaign_lead on public.whatsapp_messages (campaign_id, lead_id) where campaign_id is not null;`

**`cancel_whatsapp_campaign(p_campaign_id uuid) returns jsonb`**: authenticated.
- The caller must be the campaign's creator or an org admin (`42501`).
- Sets `cancelled_at`/`cancelled_by` (if not already), then `update whatsapp_messages set status = 'cancelled' where campaign_id = … and status = 'scheduled'`.
- Messages already `pending`/`sent` are not touched.
- Returns `{"cancelled": <count>}`.

**View `whatsapp_campaign_stats`** (`security_invoker = true`):

```sql
create or replace view public.whatsapp_campaign_stats with (security_invoker = true) as
select c.id as campaign_id, c.organization_id,
  count(m.id)                                                        as total,
  count(*) filter (where m.status = 'scheduled')                     as scheduled,
  count(*) filter (where m.status in ('sent','delivered','read'))    as sent,
  count(*) filter (where m.status in ('delivered','read'))           as delivered,
  count(*) filter (where m.status = 'read')                          as read,
  count(*) filter (where m.replied_at is not null)                   as replied,
  count(*) filter (where m.status = 'failed')                        as failed,
  count(*) filter (where m.status = 'cancelled')                     as cancelled,
  case
    when c.cancelled_at is not null then 'cancelled'
    when count(*) filter (where m.status in ('scheduled','pending')
                             or (m.status = 'failed' and m.retry_count < m.max_retries)) = 0 then 'completed'
    when count(*) filter (where m.status not in ('scheduled','cancelled')) > 0 then 'sending'
    else 'scheduled'
  end as status
from public.whatsapp_campaigns c
left join public.whatsapp_messages m on m.campaign_id = c.id
group by c.id;
```

**`preview_whatsapp_message(p_template_id uuid, p_variable_values jsonb, p_lead_id uuid) returns jsonb`**: authenticated.
- The template and lead must be in the caller's org (`42501`).
- Does **not** require the template to be sendable, so admins can preview while mapping.
- Missing manual values don't raise. They come back as errors.
- Returns `build_whatsapp_template(…, p_collect_all = true)` (`preview_text` or `errors`).

### 4.9 Inbound: C3 `record_whatsapp_inbound(p_organization_id, p_message)`

1. **Match the lead:** use the same phone rule as `ingest_form_lead`. The digits of `from` equal the digits of `coalesce(phone, contact)`, or both have ≥ 10 digits and the last 10 are equal. The lead must be in `p_organization_id`; take the oldest. No lead → return `unmatched` **without storing anything**.
2. **Idempotency:** insert into `whatsapp_webhook_events (organization_id, event_type = 'message', whatsapp_message_id = wamid, recipient_phone = from, payload = p_message, processed = true, processed_at = now())` with `on conflict do nothing` on a new unique partial index:
   ```sql
   create unique index if not exists whatsapp_webhook_events_inbound_once
     on public.whatsapp_webhook_events (whatsapp_message_id) where event_type = 'message';
   ```
   If the row already existed → return `duplicate`.
3. **Which message is this a reply to:**
   - if `context_wamid` is set, the `whatsapp_messages` row with that `whatsapp_message_id`;
   - otherwise the latest row for that lead with `status in ('sent','delivered','read')` and `sent_at >= now() - interval '7 days'`.

   If found and `replied_at` is null, set `replied_at = timestamp`.
4. **Author of entries:** `intake_settings.system_user_id` for the org, else `leads.assigned_to`. **Today** is in the org timezone (`whatsapp_send_preferences.timezone`, default `Asia/Kolkata`). Before any write, `perform set_config('leadmate.actor', v_author::text, true)` so the activity log credits triggered changes to the same author (§4.11). `true` scopes it to the current transaction.
5. **STOP rule:** take `text`, or `button_payload` when `text` is null. Upper-case it, trim it, and strip trailing `.` and `!`. If the result is exactly `STOP`, `STOP ALL` or `UNSUBSCRIBE`, the result is **opt_out**:
   - `update leads set status = 'do-not-call' where id = … and status <> 'do-not-call'` (the existing trigger logs the activity, credited to the author from step 4);
   - `update whatsapp_messages set status = 'cancelled' where lead_id = … and status = 'scheduled'`;
   - insert an interaction `kind = 'whatsapp_opt_out'`, `summary = 'Replied STOP on WhatsApp. Marked Do not call.'`, `data = p_message`, `interaction_date = today`;
   - **no task**. Return `opt_out`.
6. **Otherwise the result is reply:**
   - insert an interaction:
     - `kind = 'whatsapp_reply'`
     - `summary` = `text` cut to 500 characters, or `'[' || type || ']'` when `text` is null (e.g. `[image]`)
     - `data = p_message || {"message_id": <matched message id or null>}`
     - `interaction_date = today`
   - close the lead's open `reply_check` tasks: `is_done = true, closed_reason = 'replied', completed_at = now()`.
   - if the lead has an open task with `type = 'whatsapp_reply'`, append `E'\n' || summary` to its `note` (keep the last 2000 characters) and set `due_date = today`. Otherwise insert a task:
     - `user_id = leads.assigned_to`, `type = 'whatsapp_reply'`
     - `title = 'WhatsApp reply from ' || leads.name`, `note = summary`, `due_date = today`
   - The lead's status is **not** changed (A2). Return `reply`.

Constraint changes in the same migration:
- `tasks_type_check`: add `'whatsapp_reply'`.
- `lead_interaction_stats`: no change.

### 4.10 C1 and C2: template sync and events

**C1 `sync_whatsapp_templates`** (security definer, service_role):
- For each element, upsert on `(organization_id, name, language)`. It sets:
  - `provider_template_id = id`, `category`, `status = upper(status)`, `status_reason = rejected_reason`
  - `components`, `parameter_format`, `slots`, `supported`, `unsupported_reason`
  - `removed_at = null`, `synced_at = now()`
- Reconciles `variable_settings` (§4.3).
- Rows of the org not in the input → `removed_at = coalesce(removed_at, now())`.
- Returns the counts.

**C2 `apply_whatsapp_template_event`** (security definer, service_role). Find the template by `provider_template_id = p_value->>'message_template_id'`, else by name + language (`message_template_name`, `message_template_language`).

| `p_field` | `p_value.event` | Change |
|---|---|---|
| `message_template_status_update` | `APPROVED`, `REINSTATED` | `status = 'APPROVED'`, `status_reason = null`, `flagged_disable_date = null` |
| | `REJECTED` | `status = 'REJECTED'`, `status_reason = reason` |
| | `PAUSED` | `status = 'PAUSED'`, `status_reason = other_info->>'description'` |
| | `FLAGGED` | status unchanged, `flagged_disable_date = disable_info->>'disable_date'` |
| | `DISABLED`, `PENDING_DELETION`, other | `status = event` |
| `template_category_update` | — | `category = new_category` |

Always: insert the `whatsapp_webhook_events` row (`event_type = 'template_update'`, `payload = p_value`), then insert a `whatsapp_sync_requests` row (`reason = 'template_event'`) on conflict do nothing. Return `matched`, `sync_requested`.

**`whatsapp_sync_requests`**

```sql
create table if not exists public.whatsapp_sync_requests (
  id              uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  reason          text not null check (reason in ('manual','template_event','scheduled')),
  requested_by    uuid references public.users(id),
  requested_at    timestamptz not null default now(),
  started_at      timestamptz,
  completed_at    timestamptz,
  result          jsonb,
  error           text
);
create unique index if not exists whatsapp_sync_requests_one_pending
  on public.whatsapp_sync_requests (organization_id) where completed_at is null;
```

**`request_whatsapp_template_sync() returns uuid`**: authenticated, admins only (`42501`). Inserts `reason = 'manual'`, `requested_by = auth.uid()`, on conflict do nothing. Returns the pending row's id.

### 4.11 Changes to existing objects

**`whatsapp_messages`**:
```sql
alter table public.whatsapp_messages
  add column if not exists template_id     uuid references public.whatsapp_templates(id),
  add column if not exists automation_id   uuid references public.whatsapp_automations(id),
  add column if not exists campaign_id     uuid references public.whatsapp_campaigns(id) on delete set null,
  add column if not exists variable_values jsonb,
  add column if not exists rendered        jsonb,
  add column if not exists replied_at      timestamptz;
create index if not exists idx_wa_messages_campaign on public.whatsapp_messages (campaign_id) where campaign_id is not null;
```

**`ingest_form_lead`**: replace the "Queue the first WhatsApp template" block with:

```
v_auto := (select * from whatsapp_automations where organization_id = v_org and trigger = 'form_lead_created');
if v_auto.enabled and v_auto.template_id is not null then
   -- NEW PATH
   if template is sendable and v_digits is not null and v_lead_row.status <> 'do-not-call' then
      insert whatsapp_messages (organization_id, lead_id, user_id = v_cfg.system_user_id,
             recipient_phone = v_phone, message_type 'template', template_name = template.name,
             template_id, automation_id = v_auto.id, variable_values = v_auto.variable_values,
             content = null, status 'scheduled',
             scheduled_at = now() + make_interval(mins => v_auto.delay_minutes),   -- as built: no sending window for the first message
             purpose 'initial_outreach')
      on conflict do nothing returning id into v_msg_id;
   else
      v_msg_skip := 'template_not_sendable' | 'no_phone' | 'do_not_call';
   end if;
elsif v_auto.template_id is null and v_cfg.initial_message_enabled and v_cfg.initial_template_name is not null then
   -- LEGACY PATH: today's block, unchanged (removed in migration 11)
end if;
```

- The existing unique index `idx_whatsapp_messages_initial_once` (one `initial_outreach` per lead) still applies.
- Add `'message_skipped', v_msg_skip` to the returned JSON. The backend only logs it.

**`log_lead_activity`** (trigger function from 09): runs without a signed-in user when C3 changes a lead, so today it credits the change to the lead's `created_by`. Let callers name the actor for the transaction:
```sql
v_actor uuid := coalesce(auth.uid(),
                         nullif(current_setting('leadmate.actor', true), '')::uuid,
                         new.created_by);
```
The existing check that `v_actor` is a row in `users` (else `created_by`) stays, so a bad value can't break a write. Future automations use the same setting.

**Realtime:** add `whatsapp_templates`, `whatsapp_campaigns`, `whatsapp_sync_requests` to `supabase_realtime`, the same way as in 09 §9.

**RLS and grants:**

| Object | `authenticated` |
|---|---|
| `whatsapp_auto_fields` | select |
| `whatsapp_templates` | select (own org); update of **columns `variable_settings`, `hidden` only**, admins only (`grant update (variable_settings, hidden)` + policy `organization_id = current_org_id() and is_org_admin()`) |
| `whatsapp_automations` | select (own org); insert/update admins only |
| `whatsapp_campaigns` | select (own org). No direct insert/update/delete: use the RPCs. |
| `whatsapp_campaign_stats` | select (RLS of underlying tables) |
| `whatsapp_sync_requests` | select (own org) |
| RPCs `queue_whatsapp_campaign`, `cancel_whatsapp_campaign`, `preview_whatsapp_message`, `request_whatsapp_template_sync` | execute |
| RPCs C1–C4 | **none** (service_role only) |
| `validate_whatsapp_values`, `build_whatsapp_template` | none |

The existing `wa_messages_cancel` policy (members cancel a scheduled message) is unchanged.

### 4.12 Migration 11: legacy cleanup (run later)

Run it only when the automation has a template set and no legacy rows (`template_id is null and status in ('scheduled','pending')`, or `status = 'failed' and retry_count < max_retries`) remain:
- Drop `intake_settings.initial_message_enabled`, `initial_template_name`, `initial_template_language` and `initial_template_params`.
- Remove the legacy branch of `ingest_form_lead`.
- Update `supabase/sql/tools/setup_form_intake.sql` in the same change. Its closing `select` reads `s.initial_template_name` and would fail once the column is dropped. Report the automation's template instead (`whatsapp_automations.template_id` → `whatsapp_templates.name`), and drop the `to_regclass` guard from §4.13, because migration 10 is then required.
- Update `docs/backend/opnforms-intake-service.md` §6–§7 to point here.
- Tell the backend team so they can remove the legacy send path (backend doc §5.3).

### 4.13 Files outside the migration that change with it

These are part of the same change as migration 10 and the app release, not follow-ups.

**`supabase/sql/tools/setup_form_intake.sql`**: the script that turns on website-form intake. It creates the "MedCortico Bot" system user and the `intake_settings` row: new leads go to the first admin, with a first call due the next day.
- After the `intake_settings` insert, also insert the automation row, guarded so the script still runs on a database without migration 10:
  ```sql
  if to_regclass('public.whatsapp_automations') is not null then
    insert into public.whatsapp_automations (organization_id, trigger, template_id, enabled, created_by)
    values (v_org, 'form_lead_created', null, true, v_admin)
    on conflict (organization_id, trigger) do nothing;
  end if;
  ```
  PL/pgSQL resolves table names only when a statement runs, so this branch is harmless on a pre-10 database.
- Change the header comment from "until a template name is set in the app" to "until a template is picked in the app: Settings → Website form & WhatsApp".
- It still never overwrites existing settings, and it stays safe to re-run.

**`supabase/tests/run.sh`**: it lists files explicitly, it doesn't glob. Add `run "$sql/10_whatsapp_templates_campaigns.sql"` after 09, and `run "$here/11_whatsapp_tests.sql"` after `10_tests.sql`. Also run `setup_form_intake.sql` against the test org (see tests 25–26). The script looks the org up by name, so the test fixture must use the name set at the top of the script, or the test must substitute it.

**`docs/production-setup.md`**:
- §1 *Database*: add `supabase/sql/10_whatsapp_templates_campaigns.sql` after 09. Add 11 when §4.12 runs.
- §3 *Website form intake*, step 2: replace "Adjust … WhatsApp template in the app … Leave the template name empty until Meta approves it" with:
  1. In **Settings → WhatsApp templates**, press **Sync now**.
  2. Hide the booking-confirmation templates.
  3. Set defaults for the typed variables.
  4. In **Settings → Website form & WhatsApp**, pick the welcome template and fill its values.

  Only approved templates can be picked, so the "until Meta approves" warning goes away.
- §3, step 3 (what to give the backend team): add `medcortico_business/docs/leadmate-whatsapp.md`, and the extra PinBot callback subscriptions (inbound messages, template status and category updates; backend doc §2).
- §6 *Checklist*: add four checks. "Sync now" fills the template list. A reply from a test phone creates a "WhatsApp reply" task. `STOP` marks the lead Do not call. A small campaign sends and its numbers update.

**`docs/backend/opnforms-intake-service.md`**: the status line at the top says the sender runs "every 5 min". The backend change makes it every 60 s (backend doc §4). Update that line when the backend change is deployed.

**`docs/HANDOFF-production-rewrite.md`**: done on 2026-12-21 (backend commit status corrected; this document added to "Remaining work").


### 4.14 As built (migration 10, 2026-12-21)

`supabase/sql/10_whatsapp_templates_campaigns.sql`, tested by `supabase/tests/11_whatsapp_tests.sql` (94 checks) and `12_setup_checks.sql` (3). Where the code settles something this document left open:

- **`ingest_form_lead` result:** `message_skipped` is one of `automation_off`, `template_not_sendable`, `no_phone`, `do_not_call`, `already_queued`, or null.
- **First message timing:** `scheduled_at = now() + delay_minutes` on both the automation and the legacy path. It is not held for the sending window (changed 2026-12-21, so a new enquiry hears back at once). Campaigns (`next_window`) and the third and later retries still use the window.
- **Legacy path** runs only when there is no automation row, or the row has no template **and is switched on**. Switching the first message off in the app also stops the legacy welcome.
- **`variable_settings`:** missing manual keys are filled with `{"default": null}` instead of being rejected, so the app may send only the keys it shows. Unknown keys, auto keys, `_auto` values and non-https media defaults are still rejected. Defaults are trimmed and an empty default is stored as null.
- **Automations** are re-validated only when `template_id` or `variable_values` change, so switching a rule on or off never fails because its template was paused meanwhile. Stored `variable_values` are the complete values (defaults filled in).
- **Actor:** `public.leadmate_actor()` reads `leadmate.actor` (a non-uuid value is ignored). It is set by C3, `ingest_form_lead` and `cancel_whatsapp_campaign`.
- **Realtime** also includes `whatsapp_automations`.
- **Re-running 09** reverts `ingest_form_lead`, `log_lead_activity` and `tasks_type_check`: re-run 10 right after it (noted in both headers).

---

## 5. App changes (LeadMate team)

### 5.1 Models (`lib/src/models.dart`)

| Model | Fields |
|---|---|
| `AutoField` | `key`, `label`, `description`, `sort` |
| `WaSlot` | `key`, `component`, `kind`, `fill` (`auto`/`manual`), `autoField?`, `param?`, `index?`, `example?`. Getter `isAuto`. |
| `WaTemplate` | `id`, `name`, `language`, `category?`, `status`, `statusReason?`, `flaggedDisableDate?`, `parameterFormat`, `components` (raw map list), `slots`, `supported`, `unsupportedReason?`, `removedAt?`, `syncedAt`, `defaults` (`Map<String, String?>`, manual slot key → default, from `variable_settings`), `hidden`. Getters: `isSendable`, `manualSlots`, `autoSlots`. |
| `WaAutomation` | `id?`, `trigger`, `templateId?`, `variableValues`, `enabled` |
| `WaCampaign` | `id`, `name`, `templateId`, `variableValues`, `audience`, `sendMode`, `sendAt`, `skipped`, `createdBy`, `createdAt`, `cancelledAt?` |
| `WaCampaignStats` | the view's columns |
| `WaPreview` | `ok`, `previewText?`, `values`, `errors` |
| `CampaignQueueResult` | `campaignId?`, `willSend`, `skipped`, `sendAt`, `previews` |
| `SyncRequest` | `id`, `reason`, `requestedAt`, `startedAt?`, `completedAt?`, `result?`, `error?` |
| `WaMessage` (existing) | add `templateId?`, `campaignId?`, `automationId?`, `variableValues?`, `rendered?`, `repliedAt?` |
| `Interaction` (existing) | add `bool get isConversation => !const {'form_submission', 'whatsapp_reply', 'whatsapp_opt_out'}.contains(kind);` next to `isMessage` (D11). `isMessage` is unchanged: it counts messages the team sent, and replies are inbound. |
| `IntakeSettings` (existing) | remove `initialTemplate*` and `initialMessageEnabled` **in the release that follows migration 11**. Until then, keep reading them but stop showing them. |

### 5.2 Repository (`lib/src/data/repository.dart` + `supabase_repository.dart` + `memory_repository.dart`)

```dart
Future<List<AutoField>> autoFields();
Future<List<WaTemplate>> templates({bool includeRemoved = false});
Future<void> saveTemplateSettings(String templateId, Map<String, String?> defaults, {required bool hidden});
Future<String> requestTemplateSync();                 // rpc request_whatsapp_template_sync
Future<SyncRequest?> latestSync();                    // newest row by requested_at
Future<WaAutomation?> automation(String trigger);     // 'form_lead_created'
Future<void> saveAutomation(WaAutomation a);          // upsert on (organization_id, trigger)
Future<WaPreview> preview(String templateId, Map<String, String> values, String leadId);
Future<CampaignQueueResult> queueCampaign(CampaignDraft d, {required bool dryRun});
Future<List<WaCampaign>> campaigns();
Future<Map<String, WaCampaignStats>> campaignStats();
Future<List<WaMessage>> campaignMessages(String campaignId);
Future<int> cancelCampaign(String campaignId);
```

- `memory_repository.dart` (demo mode) must implement all of these with sample data. Include `opd_offer` and `opd_offer_v1` from §2.1, one paused template, one unsupported template and one using an unknown `_auto` name, so every screen state can be seen without a backend.
- PostgREST errors with SQLSTATE `22023`/`42501` carry a human message. Show it as-is with `describeError`.

### 5.3 Settings → **WhatsApp templates** (new card)

Visible to everyone. Editing is for admins only (others see it read-only).

```
WhatsApp templates                         Last synced 12 min ago  [ Sync now ]
──────────────────────────────────────────────────────────────────────────────
opd_offer · en          Marketing   ● Approved
welcome_doctor · en     Utility     ● Approved
diwali_offer · en       Marketing   ● Paused — "paused for 6 hours until …"
carousel_promo · en     Marketing   ⚠ Not supported: CAROUSEL is not supported
[ ] Show hidden and deleted templates
```

- **Sync now** (admins) calls `requestTemplateSync()`. While the newest `SyncRequest` has `completedAt == null`, show "Syncing…" and disable the button. When it completes, show "Synced: 2 added, 5 updated" or the `error`. Use realtime on `whatsapp_sync_requests` and `whatsapp_templates`.
- **Status chip colours:**
  - `APPROVED`: green; with `flaggedDisableDate`, amber "Flagged: WhatsApp may disable it on …"
  - `PAUSED`, `PENDING`, `IN_APPEAL`: amber
  - everything else: red
- Hidden and removed templates are listed only with the checkbox on.

**Template sheet** (tap a row):

```
opd_offer · English · Marketing · Approved
┌──────────────────────────────────────────────────────────────┐
│ Hi! I'm {{teammate_name_auto}} from MedCortico. Our Online   │
│ OPD setup is available at ₹{{price}}/month. Reply YES to get │
│ started or STOP to opt out.                                  │
└──────────────────────────────────────────────────────────────┘
Variables                                         ( Simple | Advanced )
 Variable              Filled by                     Default value
 {{teammate_name_auto}} ⚡ Automatically: Teammate's name   (from the assigned teammate · if empty: organization name)
 {{price}}             ✎ Typed when sending          [ 4,999                 ]  (optional)

Preview for  [ Dr. Priya Rao ▾ ]
 Hi! I'm Rahul Sharma from MedCortico. Our Online OPD setup is available at ₹4,999/month. …

[ ] Hide from LeadMate                                   [ Save ]
```

- **Rows are fixed:** exactly one per slot, in `slots` order. They can't be added or removed, because they come from the approved template.
- **Variable column:** `{{name}}` for body slots, `Header {{name}}`, `Header image/video/document`, `Button 2 link ending`, `Button 2 coupon code`.
- **"Filled by" is read-only text, not a dropdown** (D10):
  - `fill = auto` → "⚡ Automatically: `<AutoField.label>`", with the field's `description` underneath.
  - `fill = manual` → "✎ Typed when sending".
  - Add a one-line hint above the table: "Variables ending in `_auto` are filled automatically. All others are typed when sending. This comes from the template's approved text and can't be changed here."
- **Default value column:** a text field for manual slots only (optional). Auto slots show nothing to edit.
- **Advanced mode** (Portainer-style) lists **manual slots only**, one line each, in `key=default` form:
  ```
  price=4,999
  teammate_name=
  ```
  - `teammate_name=` means no default.
  - On switching back to Simple, or on Save, it's parsed. Show these errors inline, and don't save:
    - unknown key: "opd_offer has no variable `pricee`"
    - missing key: "Missing `price`"
    - an auto slot listed: "`teammate_name_auto` is filled automatically and has no default"
    - a value ending in `_auto`: "Values can't end in `_auto`. Whether a variable is filled automatically depends only on its name in the approved template."
- **Preview:** lead picker (default: the most recently created lead), which calls `preview(templateId, {manual defaults}, leadId)`. It shows `previewText` or the list of errors, and refreshes 500 ms after the last edit.
- **Save** → `saveTemplateSettings`. A `22023` error is shown on the sheet.
- If a re-sync changed which slots a template has (e.g. a new approved version added `{{city}}`), the first-message settings show "Enter a value for {{city}}" until the admin fills it in (§5.4).

### 5.4 Settings → **Website form & WhatsApp** (existing card, changed)

Replace the fields "Approved template name", "Template language" and "Body variables, in order" with:

```
First WhatsApp message to new website leads        [on/off]
Template   [ opd_offer · en ▾ ]          (sendable templates only)
Values
 price     [ 4,999 ]
Filled automatically: {{teammate_name_auto}} ← Teammate's name
Preview for [ latest website lead ▾ ]   "Hi! I'm Rahul Sharma …"
```

With an older template such as `opd_offer_v1` (§2.1), both `teammate_name` and `price` appear under **Values**, and nothing is listed as filled automatically.

- The on/off switch is `WaAutomation.enabled`. Template and values come from `automation('form_lead_created')`.
- **Values:** one text field per manual slot of the chosen template, pre-filled from the template default. All are required.
- When the template changes, the value fields are rebuilt from the new template's defaults.
- **Warnings:**
  - the selected template stops being sendable: "This template can't be sent (`<status>`). No first message is being sent."
  - a manual slot has no value: "Enter a value for {{x}}"
- Sending window, follow-up days, assignee and country code stay as they are today.
- **Save:** `saveIntakeSettings` (existing) + `saveSendPrefs` (existing) + `saveAutomation`.

### 5.5 People → selection and **Send WhatsApp**

- Add a **Select** button to the People header. In select mode each row has a checkbox, and the bottom bar shows `N selected · [Send WhatsApp]`.
- **Members** can only tick leads with `assignedTo == me`. Other rows show a disabled checkbox with the hint "Assigned to <name>". When a member enters select mode, the list switches to the "Assigned to me" filter (they can change filters, but others' leads stay unselectable).
- **Admins** can tick any lead.
- Rows that can never be sent to show a disabled checkbox with a reason: no phone → "No phone number", `do-not-call` → "Do not call".
- **Select all (N)** ticks every selectable row in the current filter and search.

### 5.6 Campaign wizard (sheet, 4 steps)

1. **Template:** list of sendable templates, with the approved text shown under the selected one.
2. **Values:** one row per manual slot (`{{price}} [4,999]`), pre-filled with defaults, all required. It has the same Simple/Advanced toggle as §5.3: manual keys only, and values ending in `_auto` are rejected. Auto slots are listed read-only: "Filled automatically: {{teammate_name_auto}} ← Teammate's name". This step is the only input apart from choosing recipients.
3. **When:**
   - ( ) Next sending window: "today 6:00–8:00 PM" (computed from send prefs, in the org timezone)
   - ( ) Pick date and time: date + time pickers in the org timezone, converted to UTC
   - **Name:** default `<template name> · <d MMM>`, editable.
4. **Review:** calls `queueCampaign(dryRun: true)`.
   ```
   46 messages will be sent at Tue 22 Dec, 6:00 PM
   Skipped: 3 no phone number · 1 do not call · 0 missing values
   Preview ▸ Dr. Priya Rao: "Hi! I'm Rahul Sharma …"   (up to 3)
   [ Back ]                                   [ Schedule 46 messages ]
   ```
   - Errors (`22023`/`42501`) are shown here.
   - **Schedule** calls `queueCampaign(dryRun: false)`. On success: toast "Campaign scheduled", leave select mode, open the campaign detail.

### 5.7 Campaigns list and detail

- Opened from a **Campaigns** button in the People header.
- **List:** name, template, created by, send time, status chip (Scheduled / Sending / Completed / Cancelled), and `sent · delivered · read · replied · failed` from `whatsapp_campaign_stats`. Newest first. All members see all campaigns (A1).
- **Detail:**
  - header with the same numbers and the values used;
  - list of messages: lead name, status, `rendered.values` (once sent), `error_message`. Tap a row → lead profile.
  - **Cancel remaining** (creator or admin, while `scheduled > 0`) → confirm "Cancel N scheduled messages?" → `cancelCampaign`.

### 5.8 Lead profile (`lib/src/ui/sheets/profile.dart`)

- **WhatsApp messages:**
  - title by purpose: `initial_outreach` → "Automatic WhatsApp welcome", `campaign` → "Campaign: `<campaign name>`", else "WhatsApp message";
  - show the template name, the status (existing chips) and the values sent (`rendered.values`, shown as `price: 4,999`);
  - show "Replied" when `repliedAt` is set.
  - The existing "Cancel" for scheduled messages stays.
- **Interactions:**
  - `whatsapp_reply` → "WhatsApp reply: `<summary>`"
  - `whatsapp_opt_out` → "Opted out (STOP)"
- **Call flow** (`lib/src/ui/sheets/start.dart`, `_begin`): "already talked" becomes `ws.interactionsOf(leadId).any((i) => i.isConversation)` instead of `i.kind != 'form_submission'` (D11). Otherwise a reply would pre-select Follow-up Call on the lead's first real call.

### 5.9 Today: task type `whatsapp_reply`

- `taskTypeLabel('whatsapp_reply')` → "WhatsApp reply".
- **Task sheet:**
  - title, the note (the reply text, possibly several lines);
  - buttons: **Open WhatsApp** (existing `wa.me` link), **Log conversation** (existing conversation flow), **Mark done**.

### 5.11 As built (app, 2026-12-21)

Where the app differs from §5.1–5.9, or decides something they leave open:

- **Files.** Models in `lib/src/models.dart`; the Advanced editor's parsing and the value checks in `lib/src/domain/wa_values.dart` (unit-tested); shared widgets (status chip, values editor, preview) in `lib/src/ui/whatsapp/wa_widgets.dart`; the template sheet in `template_sheet.dart`; the wizard, campaigns list and detail in `campaigns.dart`.
- **Realtime.** The four WhatsApp catalog tables are on a second channel, so the main channel keeps working on a database without migration 10. Template and sync changes reload the catalog; campaign and automation changes bump `Workspace.waVersion`, and open campaign screens reload.
- **`saveAutomation`** updates by id or inserts. A PostgREST upsert isn't possible: the column grants don't allow updating `organization_id`/`trigger`.
- **First message without a template.** The migration's automation row has no template, so a workspace set up before migration 10 keeps sending its old `intake_settings` welcome (§4.14). The card says so ("Still using the old setting: template …") until a template is picked. With no old setting it says nothing is sent.
- **Pick date and time** sends the typed wall-clock time with the org's timezone name (`2026-12-22 18:00:00 Asia/Kolkata`); Postgres converts it. No timezone package was added. Review times are shown in the device's timezone (said on screen).
- **"Next sending window"** shows the window hours and timezone. The exact first send time comes from the dry run on the Review step.
- **Profile, campaign messages:** titled "WhatsApp campaign" with a **Campaign** button that opens the campaign, instead of the campaign's name (the profile doesn't load campaigns).
- **History entries** for `whatsapp_reply` / `whatsapp_opt_out` show only the label and text, not the stored message data (it holds the sender's number and WhatsApp ids).
- **`whatsapp_reply` tasks:**
  - listed under Today's **Texts** tab;
  - shown on Today even when the lead is closed (Not interested, Can't afford, Do not call): they wrote to us;
  - closed automatically by a logged conversation (`replied`) or a call (`spoke`), like reply checks;
  - the sheet also has **We spoke on a call** and **Open <lead>**.
- **First-message card:** while the switch is on, missing or invalid values ("Enter a value for {{city}}") are listed in amber as soon as they're missing, e.g. after a re-sync adds a variable. Save shows them in red and doesn't save. The campaign wizard checks them when you press Next.
- **Select mode:** the disabled-row reason uses the teammate's first name ("Assigned to Asha"), like the rest of the app. **Select all** only adds selectable rows.
- **Demo mode** (`MemoryRepository.demo`): templates `opd_offer`, `opd_offer_v1`, `welcome_doctor`, a positional template, a paused, an unsupported, an unknown-`_auto` and a hidden booking template; the first-message automation; a finished campaign; a reply from Rao Skin Clinic with its task. Previews are rendered locally with the same auto-field rules as `whatsapp_auto_value()`. **Sync now** completes after 2 seconds.
- **Tests:** `test/engine_test.dart` group `whatsapp` (10 tests: D11, Advanced editor, value checks, status tones, reply tasks, select rules, demo campaign) and 5 widget tests in `test/ui_test.dart` (§6.2 items 2–3, reply task, People → campaign, Settings → template sheet, the first-message missing-value warning). 41 app tests in total.

### 5.10 What is *not* changing

- The manual texting templates in `organizations.templates` (check-in, missed call, payment… sent by opening WhatsApp/SMS on the phone) are unrelated and unchanged.
- The patient booking confirmations sent by the backend are unrelated. Hide those templates from LeadMate (A4).

---

## 6. Tests

### 6.1 SQL (`supabase/tests/11_whatsapp_tests.sql`, run with `supabase/tests/run.sh`)

**Sync and the `_auto` rule**

1. **`_auto` rule.** Sync a named template `{{teammate_name_auto}} … {{price}}` → slot `teammate_name_auto` has `fill = auto`, `auto_field = teammate_name_auto`; `price` has `fill = manual`, default null; `parameter_format = 'named'`.
2. **No name-matching.** Sync `{{teammate_name}} … {{first_name}}` → **both** `fill = manual`, even though `teammate_name_auto` and `first_name_auto` exist.
3. **Unknown auto name.** Sync `{{clinic_city_auto}}` → `supported = false`, `unsupported_reason` mentions `{{clinic_city_auto}}`.
4. **Only named text can be auto.** A TEXT header `{{first_name_auto}}` → auto. A URL button `https://x.com/{{1}}` and an IMAGE header → always manual.
5. Sync a positional template `{{1}} {{2}}` → slots `1` and `2`, both manual, `positional`.
6. Sync a template with an IMAGE header and a URL button `https://x.com/{{1}}` → slots `header.media` (image) and `button.<i>` (url_suffix) with the button's 0-based position as `<i>`.
7. Sync a CAROUSEL template → `supported = false` with a reason.
8. Re-sync without a template → `removed_at` set. Re-sync with it → `removed_at` null. Admin defaults in `variable_settings` are kept across syncs.
9. A template edited to add `{{city}}` → a new manual slot with `{"default": null}`. Existing defaults are unchanged.

**Settings and values**

10. An admin sets a default for an auto slot → `22023`. A default ending in `_auto` → `22023`. A member updating `variable_settings` → denied. A member updating `name` → denied.
11. Campaign or automation `variable_values` containing an auto slot key, or a value ending in `_auto` → `22023`.

**Rendering**

12. `render_whatsapp_message` for a named template → `parameter_name` present, values correct. For a positional template → no `parameter_name`, numeric order.
13. Render with `specialty_auto` and an empty specialty → not ok, error mentions `{{specialty_auto}}`. Render with `first_name_auto` and "Dr. Priya Rao" → "Priya". Empty → "Doctor".
14. Render an older template `{{teammate_name}}` with the stored value "Rahul" → "Rahul" (no lookup of the assigned teammate).
15. Render a `PAUSED` template → `hold = true`. `REJECTED` → `hold = false`, error.

**First message**

16. `ingest_form_lead` with an automation and a template → a message with `template_id`, `variable_values`, `purpose = initial_outreach`, `content` null. A resubmission → no second message.
17. `ingest_form_lead` with an automation whose `template_id` is null and legacy columns set → legacy row exactly as before (existing test still passes).

**Campaigns**

18. A member queues a campaign including another member's lead → `42501`. An admin → allowed.
19. A campaign dry run counts `no_phone`, `do_not_call`, `missing_value` correctly, and writes nothing.
20. Campaign queue → one row per eligible lead, unique per (campaign, lead). Cancel → scheduled rows cancelled, pending untouched. Stats view status transitions scheduled → sending → completed.

**Inbound**

21. Inbound from an unknown number → `unmatched`, **no rows anywhere**.
22. Inbound "Yes call me" with `context_wamid` → interaction `whatsapp_reply`, `replied_at` set on that message, reply_check tasks closed, one `whatsapp_reply` task. A second reply → same task, note appended. The same wamid again → `duplicate`.
23. Inbound "stop." → lead `do-not-call`, scheduled messages cancelled, interaction `whatsapp_opt_out`, no task.

**Template events**

24. A template event `PAUSED` → status PAUSED + sync request created. `APPROVED` → APPROVED. `FLAGGED` → status unchanged, `flagged_disable_date` set.

**Setup script (§4.13)**

25. `setup_form_intake.sql` run **after** migration 10 on a new org → `intake_settings` and one `form_lead_created` automation (`template_id` null, `enabled` true). Running it again → still one automation, existing settings unchanged.
26. `ingest_form_lead` for an org with `intake_settings` but **no** automation row → no error. It takes the legacy path: with `initial_template_name` set, a legacy row exactly as before; without it, no message.

**Review fixes**

27. Inbound "STOP" → the `status_changed` row in `activity_log` has `user_id` = the system user (not the lead's `created_by`). A normal app update by a signed-in member is still credited to that member. A `leadmate.actor` that isn't a user falls back to `created_by`.
28. A manual value `"Dr.\n  Priya   Rao"` and an auto value with double spaces → `template`, `values` and `preview_text` all contain the single-spaced text. A value of only whitespace → the missing-value error.
29. App (`test/ui_test.dart`): a website-form lead with a `whatsapp_reply` interaction opens the call-type picker without Follow-up Call pre-selected; a lead with a real conversation still gets it pre-selected.

### 6.2 App (automated: `test/engine_test.dart`, `test/ui_test.dart`)

1. `Interaction.isConversation`: false for `form_submission`, `whatsapp_reply` and `whatsapp_opt_out`; true for calls, `message` and `text_sent`.
2. A website-form lead whose only interactions are `form_submission` and `whatsapp_reply` → **New interaction** opens the call-type picker with Booked Call first and no Follow-up Call (same as the existing "Profile of a website-form lead" setup, plus a reply).
3. The same lead after a logged booked call → Follow-up Call is offered and pre-selected, as today.

### 6.3 App (manual QA script, demo mode and staging)

1. Templates list shows statuses. Sync now → Syncing… → result.
2. Open `opd_offer`. `{{teammate_name_auto}}` shows "⚡ Automatically: Teammate's name" with nothing to edit. Set the `price` default. Open `opd_offer_v1`: `teammate_name` and `price` are both "✎ Typed when sending". Advanced mode round-trips. An invalid line (unknown key, value ending in `_auto`) shows an error. The preview updates.
3. First message: pick `opd_offer`, `price` is pre-filled, save. Submit the website form on staging → profile shows "Automatic WhatsApp welcome · scheduled", then sent with values.
4. Member: select mode only allows own leads. The wizard's review counts match. Schedule → campaign detail. Cancel remaining works.
5. Reply from a test phone → task appears on Today for the assignee. The profile shows the reply. Reply STOP → lead becomes Do not call, scheduled messages cancelled.

---

## 7. Rollout (both teams)

**Where the backend is today (checked 2026-12-21).** Production runs `main`, which has only the OpnForms webhook (`ef2a229`). The legacy sender and the Spring Edge status webhook (`749d727`) are on `alpha` and `beta`, so they run only on the test server. **Production gets them together with this feature**, when `beta` is promoted to `main` at deploy time (step 2). Until then, nothing in production sends LeadMate's queued WhatsApp messages.

**One number, one callback URL.** The WhatsApp number has a single callback URL, so delivery statuses, replies and template events reach only one server. Test sync and sending on the test server; test callbacks (statuses, replies, STOP) wherever the URL points, using your own phone as a lead. At deploy, point it at production.

| Step | Who | What | Safe because |
|---|---|---|---|
| 0 | LeadMate | Prerequisite, from the current setup: `setup_form_intake.sql` has been run on production and the backend has `LEADMATE_TARGET_ORG_ID` set (`docs/production-setup.md` §3). If not, run the script first. Running it before migration 10 is fine: the data step (§4.5) then creates the automation row. | Unchanged from today. |
| 1 | LeadMate | Run migration 10 on staging, then production. | Additive. The legacy welcome keeps working (automation `template_id` is null → legacy path). |
| 2 | Backend | **Promote `beta` to `main`** with a PR (as with #14/#15), after the pre-deploy checks below. This ships the legacy sender, the status webhook and B1–B5 to production in one go. Confirm PinBot sends inbound and template callbacks. | The sender handles both row formats. |
| 3 | Backend | Check that the first sync filled `whatsapp_templates`. | |
| 4 | LeadMate | Release the app (templates, first message, campaigns, reply tasks). | |
| 5 | Admin | Hide the booking-confirmation templates. Set defaults for typed variables where useful (e.g. `price`). In Website form & WhatsApp, pick the welcome template, fill its typed values and save. | From now on, new website leads use the new path. |
| 6 | Both | Watch a week: welcome messages sent with correct values, replies creating tasks. | |
| 7 | LeadMate, then Backend | Migration 11, then remove the backend legacy path. | |

**Pre-deploy checks for step 2** (production backend):
1. **Production `.env`:**
   - `SPRINGEDGE_WEBHOOK_TOKEN` set; without it, the status webhook refuses callbacks outside dev.
   - `BOOKING_REDIRECT_URL` checked (the booking page rework, `f0d5fb1`, ships in the same promotion).
   - `ENV=prod`. `DEBUG` and `ENVIRONMENT` are no longer read (`a249c58`).
   - The new variables from backend doc §4.
2. **Nothing old goes out by surprise.** The sender starts on its own (`LEADMATE_WHATSAPP_SENDER_ENABLED` defaults to true) and sends every due row:
   ```sql
   select status, count(*) from whatsapp_messages
   where message_type = 'template' and status in ('scheduled', 'failed') group by 1;
   ```
   Cancel anything unexpected, or deploy with `LEADMATE_WHATSAPP_SENDER_ENABLED=false` and turn it on after checking.
3. **Callback URL** points at production, `?token=` included, with the extra subscriptions from backend doc §2.
4. **The promotion also ships** `194d20c` (v1 slot routes marked deprecated, still served), `a249c58` (`ENV`), `f0d5fb1` (booking page), `299ee07`/`affdbe6` (workflow and compose). Check the test server has run them.

**Rollback:** production had no sender before this release. Rolling back to the previous `main` stops all LeadMate sending: queued rows wait as `scheduled` and go out when a fixed version is deployed. Rolling back to a version **with** the sender but without the new path (e.g. `beta` at `749d727`) makes new-format rows fail ("Message has no template to send"). Before such a rollback:
- turn off the first-message automation;
- cancel scheduled campaigns, **or** set `LEADMATE_WHATSAPP_SENDER_ENABLED=false` until the fix.

---

## 8. Later: more automation triggers (not in this release)

The rule table (§4.5) is built so that these only need a new `trigger` value, a database trigger or a scheduled check, and a row in the app's Automations list:

| Trigger | Fires when | Needs |
|---|---|---|
| `status_changed` | A lead's status changes to the value in `conditions.status` | trigger on `leads` |
| `demo_scheduled` | A demo is scheduled; sends `delay_minutes` before/after | trigger on `tasks` (`deliver_demo`), a `demo_date_auto` field |
| `no_reply` | N days after a message with no reply | periodic check (backend loop or `pg_cron`) |
| `lead_reassigned` | `assigned_to` changes | trigger on `leads` |
| `renewal_due` | N days before a paid plan ends | periodic check |

Each future rule also needs **stop conditions** checked at send time (e.g. "cancel if the lead replied or changed status"). They go in `render_whatsapp_message` as a new `hold: false` error, "Automation conditions no longer met", which cancels instead of failing. Design that when the first new trigger is built.
