# LeadMate production rewrite: status and next steps

**Last updated:** 2026-12-21 (WhatsApp templates/campaigns plan reviewed; backend status corrected)
**Branch:** `production-rewrite`, based on upstream/main `56a953e`. The Flutter app is committed (`a9cf07b`); the WhatsApp plan is `09a8f33`.
**Repos:**
- origin = fork https://github.com/TheBlutarch/LeadMate
- upstream = kanishkghonge/LeadMate

## To resume, tell the agent

> Continue the LeadMate production rewrite. Read `docs/HANDOFF-production-rewrite.md` first, then work through "Remaining work".

## Goal

Build a production version of the approved web prototype (removed from the repo on 2026-12-16; see commit `56a953e`):
- **App:** Flutter, running on web, Windows, macOS, Linux, Android and iOS, with the same UI as the prototype.
- **Backend:** Supabase, using the documented schema. The database is **empty**, so no data migration is needed.
- **Lead intake:** OpnForms webhook → a backend service on the Oracle VPS, built by the backend team from our spec → lead, first call, and the first WhatsApp template message scheduled for the existing daily sender.
- **Sign-in:** Google, plus email/password. Invite-only.

## Done

| Area | Where | Status |
|---|---|---|
| Database migration | `supabase/sql/09_production_rewrite.sql`, with baseline copies in `supabase/sql/baseline/` | 51 security and intake checks pass (`supabase/tests/run.sh`, Docker) |
| Backend spec | `docs/backend/opnforms-intake-service.md` and `opnforms-form-fields.json` | All 47 field IDs checked against the live form |
| Flutter app | repo root (`lib/`, `test/`, platform folders): domain engine, Supabase/memory repositories, workspace store, every screen and sheet, auth (Google on web, mobile and desktop loopback; email/password; claim_membership), platform config | `flutter analyze` clean; 24 tests pass (18 engine, 6 UI flow/screenshot); `flutter build web` and `flutter build linux` succeed; the Linux app launches |
| Docs | `README.md`, `docs/production-setup.md` (database, first admin, system user, intake, auth URLs, builds) | Written |

Screenshots for visual review are in `test/goldens/`. Regenerate them with `flutter test test/ui_test.dart --update-goldens`.

The OpnForms webhook in the separate `medcortico_business` repo calls `ingest_form_lead` and is in production (`main`, `ef2a229`). The WhatsApp sender and the Spring Edge status webhook (`749d727`) are on `alpha`/`beta` only, i.e. the test server; production gets them with the WhatsApp feature (`docs/whatsapp-templates-campaigns.md` §7). Before a new deploy of the intake, run `supabase/sql/tools/setup_form_intake.sql` and set `LEADMATE_TARGET_ORG_ID` to the new organization id on the server.

## Remaining work

1. **Commit and push**, only when the user asks. Check for secrets first. `env.json` is git-ignored; do not commit `.agents/`.
2. **End-to-end test against a real Supabase project.** Follow `docs/production-setup.md`, then:
   - sign in on web and desktop with Google and with email;
   - invite a second account and check that Realtime syncs both ways;
   - run `ingest_form_lead` through the backend service, or by hand with the service key.
3. **Builds not yet verified on this machine:** Android (an SDK exists on the disk, but no build has been run), iOS and macOS (need a Mac), and Windows (needs Windows). The platform config is in place: Android intent filter and INTERNET permission, iOS URL scheme, macOS network entitlements.
4. **WhatsApp templates, automations and campaigns** (Spring Edge / PinBot, `docs/whatsapp-templates-campaigns.md`; backend half: `medcortico_business/docs/leadmate-whatsapp.md`). Built: migration 10 (tested, not yet run on production), the backend on `alpha` (template sync, rendered sends, inbound replies, template events), and the app screens (§5.11 "As built"). Left:
   - run migration 10 on the LeadMate database, **before** deploying the backend to the test server: it calls the new database functions;
   - end-to-end test on the test server (the plan's §6.3);
   - promote the backend to `main` and deploy (the user does this); then migration 11 (§4.12) once every organization has picked a template.
5. **Possible add-ons**, none of which were requested:
   - "on call" presence (Supabase Realtime Presence);
   - an offline write queue (writes currently need a connection and reload on failure);
   - paging interactions once the history grows large;
   - Inter font bundling.

## Decisions to keep

- **Writes:** every user action is one atomic `apply_changeset` call. Org, creator and author are forced on the server.
- **Tasks are completed only on save,** never on open.
- **Draft leads** stay in memory until their first interaction is saved.
- **Demo feedback task IDs** are uuid v5 of (lead, date) with on-conflict ignore, so two devices never create two tasks.
- **My work** means tasks of leads assigned to me, plus my personal to-dos.
- **Scripts, templates and settings** live in `organizations.scripts`, `.templates` and `.settings`, shared by the team.
- **Form leads:**
  - the lead name is the practice name (backend spec, open question Q3);
  - scripts and the WhatsApp `first_name` use the contact person;
  - a form submission, a WhatsApp reply or a STOP doesn't count as a conversation (`Interaction.isConversation`), so the first call starts with the call-type picker, Booked Call first.
- **Screenshots** are review-only. Demo data uses times relative to now, so normal test runs don't compare pixels.

## Environment (this machine)

- Run `source ~/.zshenv` before Flutter commands. It puts Flutter on PATH and sets `PUB_CACHE=/home/tanuj/Disks/Movies/android_dev/pub-cache`.
- Docker works. Leave the existing `medcortico_business-api` image alone.

## For the user

- Upstream `main` has a `team-sync.js` that points the prototype at a **different** Supabase project (`hcptwmntrrhkbsgcldag`), with a JSON-blob schema and a publishable key committed publicly. The production app doesn't use it.
- Open questions Q1–Q5 are in the backend spec: template name and params, the BSP payload format, the lead name, sender behaviour, and the phone format.
