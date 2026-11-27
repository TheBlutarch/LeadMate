# LeadMate lead flow

Every path a lead can take, from the first tap through calls, texts, demos and billing. Each diagram matches a function in `app.js`. "N days" is the re-engage delay in Settings → Texting (default 90).

## Status map

```mermaid
flowchart LR
  N["New / Active"] -->|"first follow-up scheduled"| F["Follow up"]
  N -->|"Wants a demo"| D["Demo"]
  F -->|"Wants a demo"| D
  N -->|"Paid"| P["Paying · client"]
  F -->|"Paid"| P
  D -->|"Paid / billing saved"| P
  F -->|"3 texts, no reply"| NR["No response"]
  NR -->|"call answered or reply logged"| F
  N -->|"Not interested"| NI["Not interested"]
  F -->|"Not interested"| NI
  D -->|"Not interested"| NI
  F -->|"Can't afford"| CA["Can't afford"]
  N -->|"Do not contact"| DNC["Do not call"]
  F -->|"Do not contact"| DNC
  NI -->|"re-engage text after N days"| RE["Re-engage loop"]
  CA -->|"re-engage text after N days"| RE
  NR -->|"re-engage if nothing open"| RE
  RE -->|"they reply or you talk on a call"| F
  DNC -->|"you talk and they don't refuse again"| F
  P -->|"renewal at plan end"| P
```

Any status can also be set by hand from the profile dropdown or the Demo / Not interested / No response buttons on the People list.

## Entry

```mermaid
flowchart TD
  A["Tap + or Lead"] --> B["Search name, phone, @handle, email"]
  B -->|"match found"| C["Existing contact card"]
  B -->|"New contact"| D["New contact form"]
  D -->|"same phone digits, handle or email"| C
  D -->|"new"| E["Draft lead · discarded if you cancel before saving an interaction"]
  C -->|"Continue"| G{"Do not call?"}
  PR["Profile · Record call"] --> G
  RC["Reply check · We spoke on a call"] --> G
  TK["Call task · Start call"] --> G
  G -->|"confirm declined"| X["Stop"]
  G -->|"not DNC or confirmed"| H{"Phone saved?"}
  H -->|"no"| H2["Add number or continue without"]
  H -->|"yes"| I{"Any past interactions?"}
  H2 --> I
  I -->|"yes"| FU["Follow-up call"]
  I -->|"no"| T{"How did you connect?"}
  E --> T
  T -->|"Booked Call"| BK["Booked call script"]
  T -->|"Cold Call"| CC["Cold call script"]
  T -->|"Message conversation"| MSG["Message conversation"]
  PM["Profile · Log message"] --> MSG
  RY["Reply check · Yes, log what they said"] --> MSG
```

Once a lead has any interaction, every later call uses the follow-up form. The cold and booked scripts are for first contact only.

## Booked call script

```mermaid
flowchart TD
  O{"Good time to talk?"}
  O -->|"No"| CB["When to call back?<br/>Today · Tomorrow · Specific · No date"]
  CB --> S1["Save as Asked to call later"]
  O -->|"Not interested"| OUT
  O -->|"Yes"| SP["Specialty"] --> CI["City"] --> SU{"Own setup?"}
  SU -->|"Yes"| EC{"Makes content?"}
  EC -->|"Yes"| ED["Duration"] --> EF["Followers"] --> EV["Pitch: convert followers,<br/>free clinic page"] --> OUT
  EC -->|"No"| EN["Pitch: custom clinic webpage"] --> OUT
  SU -->|"No"| NC{"Online OPD pitch ·<br/>makes content?"}
  NC -->|"Yes"| D2["Duration"] --> F2["Followers"] --> CV["Pitch: 3 AM booking"] --> OUT
  NC -->|"No"| PL{"Planning to make content?"}
  PL -->|"Yes"| CM["Suggest ContentMate ·<br/>mark link shared"] --> S2["Save as ContentMate suggested"]
  PL -->|"No"| NE["Polite close"] --> S3["Save as Not making content"]
  S2 --> PK["No 2-day call · re-engage text in N days"]
  S3 --> PK
  OUT{"Outcome"}
  OUT --> W1["Will let me know"]
  OUT --> W2["Not interested · reason required"]
  OUT --> W3["Wants to pay / proceed<br/>Pending · Link sent · Paid"]
  OUT --> W4["Wants a demo · details, status,<br/>optional date"]
  OUT --> W5["Asked to call later · time required"]
  OUT --> W6["Do not contact"]
  OUT --> W7["Other · details"]
```

## Cold call script

```mermaid
flowchart TD
  O{"Good time to talk?"}
  O -->|"No"| CB["Callback timing<br/>Specific · 1 week · Next month · No date"] --> S1["Save as Asked to call later"]
  O -->|"Yes"| OPD["Pitch Online OPD"] --> IN{"Interested?"}
  IN -->|"No"| OUT
  IN -->|"Yes"| LO["Practice location"] --> SPc["Specialty"] --> SE["Own setup? · recorded only"] --> CO{"Makes content?"}
  CO -->|"Yes"| DU["Duration"] --> FO["Followers"] --> OUT
  CO -->|"No"| PLc{"Planning content?"}
  PLc -->|"Yes"| CMc["Mention ContentMate"] --> OUT
  PLc -->|"No"| OFF["Offer offline clinic setup"] --> OUT
  OUT{"Outcome"}
  OUT --> W1["Will let me know"]
  OUT --> W2["Not interested · reason required"]
  OUT --> W3["Wants to pay · Pending, Paid, Not paid"]
  OUT --> W4["Wants a demo · details, optional date"]
  OUT --> W5["Asked to call later · timing"]
  OUT --> W6["Do not contact"]
  OUT --> W7["Other"]
```

## Cold and booked outcomes

| Outcome | Status after | Tasks created |
|---|---|---|
| Will let me know | Follow up | Check-in text in 2 days |
| Not interested | Not interested | All tasks closed · re-engage text in N days |
| Wants to pay, Paid | Paying | Sales tasks closed · billing and renewal start when Billing is filled in |
| Wants to pay, link already sent | Follow up | Call in 2 days |
| Wants to pay, not paid / pending | Follow up | Payment-link text today |
| Wants a demo, with date | Demo | Demo task on that date · reminder text the day before |
| Wants a demo, no date | Demo | Call in 2 days |
| Asked to call later | Follow up | Call at the chosen time, or in 2 days if no date |
| Do not contact | Do not call | All tasks closed, no re-engage |
| ContentMate suggested / Not making content (booked) | Follow up | Re-engage text in N days |
| Other | Follow up | Call in 2 days |

If the lead was already closed (Not interested, Can't afford, Do not call), any outcome other than Not interested or Do not contact reopens it as Follow up first.

## Follow-up call (every call after the first)

```mermaid
flowchart TD
  INTRO["Review history and doctor info"] --> C{"Call connected?"}
  C -->|"No"| NO["No answer · Busy · Switched off ·<br/>Invalid number · Other + details"]
  NO --> R{"Retry · Invalid number defaults to No action"}
  R -->|"Tomorrow"| r1["Call +1 day"]
  R -->|"In one week"| r2["Call +7 days"]
  R -->|"Choose a date"| r3["Call on date"]
  R -->|"No action"| r4["No new task"]
  NO -.->|"No answer, Busy, Switched off"| TC["Missed-call text today"]
  C -->|"Yes"| SPK{"Spoke to the doctor?"}
  SPK -->|"No"| SN{"Reason · next action"}
  SN -->|"Call in one week"| s1["Call +7 days"]
  SN -->|"Choose a date"| s2["Call on date"]
  SN -->|"No action"| s3["No new task"]
  SPK -->|"Yes"| OC{"Outcome · must be chosen"}
  OC -->|"Will let you know"| WL{"Agreed to future contact?"}
  WL -->|"Yes, with date"| w1["Call on date + check-in text +2d"]
  WL -->|"Yes, no date"| w2["Check-in text +2 days"]
  WL -->|"No"| w3["No new task"]
  OC -->|"Wants a demo"| DM{"Demo date given?"}
  DM -->|"yes"| DT["Demo · demo task +<br/>reminder text day before"]
  DM -->|"no"| DN["Demo · call +2 days"]
  OC -->|"Wants to pay"| P{"Payment status"}
  P -->|"Paid"| PAID["Paying · sales tasks closed"]
  P -->|"Pending / Not sent, link not sent"| PT["Payment-link text today"]
  P -->|"Pending, link already sent"| PC["Call +2 days"]
  OC -->|"Asked to call later"| AL{"When?"}
  AL -->|"Specific date / Next month"| a1["Call on date"]
  AL -->|"In one week"| a2["Call +7 days"]
  AL -->|"No date"| a3{"Then"}
  a3 -->|"Occasional list"| a4["Call +30 days"]
  a3 -->|"No action"| a5["No new task"]
  OC -->|"Not interested · reason"| NI["Closed · re-engage in N days"]
  OC -->|"Can't afford"| CA["Closed · re-engage in N days"]
  OC -->|"Do not contact"| DNC["Do not call · all tasks closed"]
  OC -->|"Other · details"| OT["Call +2 days"]
```

Every branch ends on the "Interaction saved" sheet, which offers "Text them tomorrow". A closed lead you spoke to (or chose to retry, unless Do not call) is reopened as Follow up, so its callback is kept. A paying client keeps the callback too.

## Message conversation (WhatsApp, SMS, Instagram, email)

```mermaid
flowchart TD
  M["Channel · who wrote first · what was said"] --> CLR["Closes open reply checks and due check-in / nudge texts<br/>(payment, demo-reminder and renewal texts stay)"]
  CLR --> RO{"Lead was closed or No response?"}
  RO -->|"yes, outcome isn't NI / DNC"| RO2["Reopened as Follow up"]
  RO -->|"no"| MO
  RO2 --> MO{"Outcome"}
  MO -->|"Will let me know"| m1["Check-in text +2 days"]
  MO -->|"Wants a demo"| m2["Demo · demo task if date given,<br/>else check-in text +2d"]
  MO -->|"Wants to pay"| m3{"Paid?"}
  m3 -->|"Paid"| m3a["Paying · sales tasks closed"]
  m3 -->|"Pending"| m3b["Payment-link text today"]
  MO -->|"Follow up later"| m4{"Follow up by"}
  m4 -->|"Text"| m4a["Check-in text on date"]
  m4 -->|"Call"| m4b["Call on date"]
  MO -->|"Not interested · reason"| m5["Closed · re-engage in N days"]
  MO -->|"Do not contact"| m6["Do not call · all tasks closed"]
  MO -->|"Other"| m7["Check-in text +2 days"]
```

## After every call (`afterCall`)

```mermaid
flowchart TD
  A["Call saved · callback task created if one was chosen"] --> B["Close this lead's due call tasks,<br/>except the one just scheduled"]
  B --> FB{"Was one a demo feedback call and they answered?"}
  FB -->|"yes"| FB2["Demo marked feedback recorded"]
  FB -->|"no"| C
  FB2 --> C{"Missed call?"}
  C -->|"no"| D["Close reply checks and missed-call texts ·<br/>No response becomes Follow up"]
  C -->|"yes"| E
  D --> E{"Status now"}
  E -->|"just became Paying"| G["Close sales tasks except renewal and this callback"]
  E -->|"Not interested / Can't afford"| H["Close all tasks ·<br/>re-engage text in N days"]
  E -->|"Do not call"| I["Close all tasks · never re-engage"]
  E -->|"open"| TT{"Text them tomorrow ticked?"}
  TT -->|"yes"| TT2["Check-in text tomorrow"]
  TT -->|"no"| J
  TT2 --> J{"No action chosen?"}
  J -->|"yes"| K["Stop"]
  J -->|"no"| L["Missed → missed-call text today<br/>Will let … know → check-in text +2d<br/>Wants to pay, unpaid, link not sent → payment text today"]
  L --> M{"Any open task left?"}
  M -->|"no"| N["Call +2 days"]
  M -->|"yes"| O["Done"]
```

## Texts, reply checks and re-engagement

```mermaid
flowchart TD
  TX["Text task due on Today"] -->|"Open in WhatsApp/SMS/IG/email · Mark sent"| LOG["Logged as Text sent ·<br/>reply check +2 days"]
  TX -->|"Skip"| SK["Closed as skipped"]
  TX -->|"Reschedule"| TX
  LOG --> RQ{"Did they reply?"}
  RQ -->|"Yes"| MSG["Log conversation"]
  RQ -->|"We spoke on a call"| FU["Follow-up call"]
  RQ -->|"No, text 1 or 2 of 3"| NU["Nudge text tomorrow"] --> TX
  RQ -->|"No, text 3 of 3"| NR["Status No response"]
  NR -->|"if nothing open"| RE
  CL["Not interested / Can't afford"] --> RE["Re-engage text after N days"]
  RE -->|"Mark sent"| RRC["Re-engage reply check +2d"]
  RRC -->|"No reply"| STAY["Stays closed"]
  RRC -->|"Yes"| MSG2["Log conversation · reopens as Follow up"]
  RRC -->|"Spoke on a call"| FU2["Follow-up call · reopens as Follow up"]
  AI["Daily AI brief · paste JSON"] -.->|"can switch a call to a text or back"| TX
```

Demo-reminder texts don't create a reply check. On Today, the checkbox on a call or reply-check task opens it so you record what happened; other tasks are ticked off directly.

## Demos, clients and renewals

```mermaid
flowchart TD
  DS["Status Demo"] --> DV["Demos tab · stage requested → delivered →<br/>approved → production · feedback date"]
  DD["Demo task from a dated call or message"] -->|"Mark demo delivered"| FB2["Feedback call tomorrow"]
  DV -->|"feedback date reached"| FB["Feedback call on Today"]
  FB --> FU["Follow-up call · demo marked feedback recorded"]
  FB2 --> FU
  FU -->|"set a new feedback date"| DV
  DV -->|"Paid"| BILL["Billing form · one-time, monthly,<br/>months paid, plan length"]
  DV -->|"Not interested"| CLX["Closed · re-engage in N days"]
  BILL --> CLIENT["Client · Paying · counted in total and MRR"]
  CLIENT --> REN["Renewal to-do at plan end"]
  REN -->|"Text a renewal reminder"| RT["Renewal text"]
  REN -->|"Billing updated"| REN
```

A lead marked Paying from a call or the dropdown has no billing or renewal task until you open Billing from the profile or Clients tab.

## WebDAV backups

```mermaid
flowchart TD
  AS["Auto-sync every 5 min"] --> E{"Any leads or tasks?"}
  E -->|"no"| SKIP["Skip · never uploads an empty database"]
  E -->|"yes"| UP["Upload leadmate-autosync-DEVICE-DATE.json<br/>(one file per device per day)"]
  MU["Upload now"] --> MU2["leadmate-manual-TIMESTAMP.json<br/>asks first if there is no data"]
  DL["Download backup"] --> LIST{"Server lists backups?"}
  LIST -->|"yes"| PICK["Choose a backup, newest first"]
  LIST -->|"no"| LEG["Try leadmate-backup.json"]
  PICK --> CONF["Shows its lead and task counts · confirm"]
  LEG --> CONF
  CONF --> RS["Replaces data on this device"]
```
