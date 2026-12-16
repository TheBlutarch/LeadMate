# LeadMate production setup

These steps take an empty Supabase project, with the baseline schema already in place, to a working team workspace. Do them in order. Wherever the SQL says `<ORG>`, substitute the organization's id.

## 1. Database

1. **Baseline.** Run the baseline scripts in `supabase/sql/baseline/` (01, 02, 03, 04, 06, 07, 08) if the project doesn't have them yet. Skip `05-seed-data.sql`.
2. **Migration.** Run `supabase/sql/09_production_rewrite.sql` in the SQL editor. It runs as a single transaction and is safe to re-run.
3. **Optional local check.** `supabase/tests/run.sh` applies the same SQL to a throwaway Postgres in Docker and runs 51 security and intake checks.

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

1. Create the system user that form leads are credited to. It can never sign in: `.invalid` addresses can't receive mail, so the email can never be confirmed.
   ```sql
   insert into users (organization_id, email, full_name, role, is_system)
   values ('<ORG>', 'website-form@leadmate.invalid', 'Website form', 'member', true)
   returning id;                                    -- <SYSTEM_USER>
   ```
2. Configure intake. You can also do this in the app later, under **Settings → Website form & WhatsApp**.
   ```sql
   insert into intake_settings (organization_id, default_assignee_id, system_user_id,
                                initial_template_name, initial_template_language, initial_template_params)
   values ('<ORG>', '<ADMIN_USER_ID>', '<SYSTEM_USER>', null, 'en', '["first_name"]');
   ```
   Leave `initial_template_name` null until the Meta template is approved. Until then, nothing is sent.
3. Give the backend team:
   - `docs/backend/opnforms-intake-service.md`;
   - `<ORG>`;
   - the project URL and its **service-role** key. Share the key privately, and only for the VPS.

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
