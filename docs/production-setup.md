# LeadMate production setup

These steps take an empty Supabase project, with the baseline schema already in place, to a working team workspace. Do them in order. Wherever the SQL says `<ORG>`, substitute the organization's id.

## 1. Database

1. **Baseline.** Run the baseline scripts in `supabase/sql/baseline/` (01, 02, 03, 04, 06, 07, 08) if the project doesn't have them yet. Skip `05-seed-data.sql`.
2. **Migrations.** Run `supabase/sql/09_production_rewrite.sql`, then `supabase/sql/10_whatsapp_templates_campaigns.sql`, in the SQL editor. Each runs as a single transaction and is safe to re-run. If 09 is ever re-run, re-run 10 after it (10 replaces two of 09's functions).
3. **Optional local check.** `supabase/tests/run.sh` applies the same SQL to a throwaway Postgres in Docker and runs 147 security, intake and WhatsApp checks.

## 2. Organization and first admin

1. Create the organization:
   ```sql
   insert into organizations (name, settings)
   values ('MedCortico', '{"countryCode":"91","reengageDays":90}')
   returning id;                                    -- this is <ORG>

   insert into whatsapp_send_preferences (organization_id, preferred_start_hour, preferred_end_hour, timezone)
   values ('<ORG>', 18, 20, 'Asia/Kolkata')
   on conflict (organization_id) do nothing;
   ```
2. The first admin signs in to the app once, with Google or email (see §4). They'll see "You're not on a team yet". That's expected, and it means their `auth.users` row now exists.
3. Make them an admin:
   ```sql
   insert into users (id, organization_id, email, full_name, role)
   select id, '<ORG>', lower(email),
          coalesce(raw_user_meta_data->>'full_name', raw_user_meta_data->>'name', split_part(email, '@', 1)),
          'admin'
   from auth.users where lower(email) = 'admin@yourcompany.com';
   ```
4. They tap **Try again** and they're in.

From then on, admins invite everyone else from **Settings → Team**. An invitee signs in with the invited address (Google, or email + password with a confirmed email) and joins automatically. There's no link to click.

## 3. Website form intake (OpnForms)

1. Set the organization name at the top of `supabase/sql/tools/setup_form_intake.sql` and run it. It creates the "MedCortico Bot" system user (form leads, WhatsApp replies and opt-outs are credited to it), the `intake_settings` row and, after migration 10, the first-message automation: leads go to the first admin, with a first call due the next day. It is safe to re-run.
2. Set up the WhatsApp messages in the app:
   1. In **Settings → WhatsApp templates**, press **Sync now** (the backend fetches the approved templates from Spring Edge).
   2. Open the booking-confirmation templates and tick **Hide from LeadMate**.
   3. Open the templates you'll use and set defaults for the typed variables (e.g. `price`). Variables ending in `_auto` are filled automatically.
   4. In **Settings → Website form & WhatsApp**, pick the welcome template, fill its values and adjust the assignee and follow-up delay.

   Only approved templates can be picked. Until a template is picked, nothing new is sent (a workspace set up before migration 10 keeps using its old welcome setting until then).
3. Give the backend team:
   - `docs/backend/opnforms-intake-service.md` and `medcortico_business/docs/leadmate-whatsapp.md`;
   - `<ORG>`;
   - the project URL and its **service-role** key. Share the key privately, and only for the VPS;
   - a reminder that the Spring Edge (PinBot) callback must also deliver inbound messages and template status and category updates, not only delivery statuses (backend doc §2).

## 4. Authentication

In the Supabase dashboard, under **Authentication**:

| Setting | Value |
|---|---|
| Providers → Email | Enabled. **Confirm email: ON.** `claim_membership` only honours verified emails. |
| Providers → Google | Enabled, with a Google Cloud OAuth client of type *Web application*. Its authorized redirect URI is `https://<project-ref>.supabase.co/auth/v1/callback`. |
| URL Configuration → Site URL | The web app's address, e.g. `https://app.example.com`. Email links on desktop open here. |
| URL Configuration → Redirect URLs | See the list below. |
| Sign-ups | Leave them enabled: invitees need to create their account. Anyone else who signs up sees "not on a team" and can read nothing, because RLS gives them no rows. |

**Redirect URLs to add:**
- The web app address, plus `http://localhost:*` for local development.
- `com.medcortico.leadmate://login-callback` (Android and iOS).
- `http://127.0.0.1:53682/auth-callback`, `http://127.0.0.1:53683/auth-callback` and `http://127.0.0.1:53684/auth-callback` (Windows, macOS and Linux).

## 5. Build and ship the app

In the repo root, copy `env.example.json` to `env.json` and fill in the project URL and its **publishable** (anon) key. `env.json` is git-ignored. Then build:

```bash
flutter build web     --release --dart-define-from-file=env.json   # host build/web on any static host
flutter build apk     --release --dart-define-from-file=env.json   # or appbundle for Play
flutter build ios     --release --dart-define-from-file=env.json
flutter build macos   --release --dart-define-from-file=env.json
flutter build windows --release --dart-define-from-file=env.json
flutter build linux   --release --dart-define-from-file=env.json
```

- If the web app is served from a sub-path, add `--base-href /path/`.
- Store builds still need the usual signing setup: Play keystore, Apple team and provisioning, Windows/macOS code signing.

## 6. Checklist

- [ ] An admin can sign in and sees the empty workspace.
- [ ] An invited teammate can sign in and sees the same leads. A change on one device appears on the other within about a second (Realtime).
- [ ] A test form submission creates a lead with a call due today and, once a template is set, a `scheduled` WhatsApp row in the next 6–8 PM IST window.
- [ ] The existing WhatsApp sender claims rows (`scheduled → pending`) and skips `cancelled` ones (backend spec §7).
- [ ] **Sync now** in Settings → WhatsApp templates fills the template list.
- [ ] A WhatsApp reply from a test phone creates a "WhatsApp reply" task on Today for the lead's assignee.
- [ ] Replying `STOP` marks the lead Do not call and cancels its scheduled messages.
- [ ] A small campaign (People → Select → Send WhatsApp) sends, and its numbers update in Campaigns.
