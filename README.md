# LeadMate

This is the production LeadMate app for web, Android, iOS, Windows, macOS and Linux, backed by Supabase. It is the production rewrite of the approved web prototype (still in git history at commit `56a953e`): the same screens, wording and follow-up rules, now shared by the whole team.

## Run

```bash
flutter run --dart-define=DEMO=true                # sample data, no backend, nothing saved
cp env.example.json env.json                       # then fill in the Supabase URL + publishable key
flutter run --dart-define-from-file=env.json       # real workspace (sign-in required)
```

Setting up the Supabase project, the first admin and sign-in is covered in [`docs/production-setup.md`](docs/production-setup.md).

## Test

```bash
flutter analyze
flutter test                                       # workflow rules + UI flows on demo data
flutter test test/ui_test.dart --update-goldens    # re-render screenshots into test/goldens/ for visual review
supabase/tests/run.sh                              # database security + intake checks (needs Docker)
```

## How it is put together

| Path | What it does |
|---|---|
| `lib/src/domain/engine.dart` | The follow-up rules, ported one-to-one from the prototype's workflow and texting layers: one open call per lead, closing a lead queues a re-engage text, texts get reply checks, then nudges, then No response, and so on. |
| `lib/src/domain/tx.dart` | Each user action edits working copies of rows. The transaction diffs them into **one** `apply_changeset` call: inserts, changed columns only, and deletes, applied atomically on the server. |
| `lib/src/state/workspace.dart` | The organization's leads, open tasks and interactions in memory. Writes appear immediately and are saved in order; if a save fails, the data reloads. Realtime brings in teammates' changes. |
| `lib/src/data/` | `SupabaseRepository` for production; `MemoryRepository` for demo mode and tests. |
| `lib/src/ui/` | Screens (`views/`) and bottom sheets (`sheets/`) built from the shared widgets in `common.dart`. Colours and badges come from `theme.dart`, matching the prototype's stylesheet. |
| `lib/src/auth/` | Sign-in: Google (web redirect, mobile deep link, desktop loopback on 127.0.0.1:53682–53684) or email/password. Access comes from `claim_membership()`, which only lets in invited, verified emails. |

### Differences from the prototype

- **Kept per organization:** scripts, templates, business context and texting settings live in the organization's settings rather than on each device. Edits to SAY boxes are shared by the team.
- **Team features:**
  - Today has a "My work / Whole team" switch, and People has an "Assigned to me" chip.
  - Leads can be reassigned from their profile; history shows who recorded each entry.
  - Settings covers team invites and roles, and shows recent activity.
- **Website form leads:**
  - They arrive automatically.
  - Their profile shows the form answers and the automatic WhatsApp welcome, which can be cancelled while it is still scheduled.
  - The first call on them starts as a call, not a follow-up, and greets the form's contact person.
- **Opening a task no longer completes it.** It is completed when you save what happened.
- **Removed:** export/import, WebDAV, demo data and "start fresh" (all handled by the database now), and resuming unfinished forms. The simulated date is in debug builds only.

## Repository layout

| Path | Contents |
|---|---|
| `lib/`, `test/`, `android/`, `ios/`, `web/`, `windows/`, `macos/`, `linux/` | The Flutter app |
| `supabase/sql/` | Database: baseline scripts 01–08, migration `09_production_rewrite.sql`, and one-off tools |
| `supabase/tests/` | Docker-based database tests |
| `docs/production-setup.md` | Setting up Supabase, sign-in and the first admin |
| `docs/backend/` | Spec for the OpnForms → Supabase intake service (backend team) |
| `docs/lead-flow.md` | The follow-up rules as flow diagrams |

The web build carries `web/CNAME` (`leadmate.medcortico.com`) for GitHub Pages.
