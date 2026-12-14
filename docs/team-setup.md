# LeadMate team workspace

LeadMate syncs leads, tasks, call scripts and texting settings for the whole team through Supabase
(project `leadmate`, Mumbai region). Each person signs in with a username and password.

## Add a teammate (admin, ~30 seconds each)

1. Open the Supabase dashboard → project **leadmate** → **Authentication → Users → Add user → Create new user**.
2. Email: `<username>@leadmate.local`, for example `tanujrana@leadmate.local`.
3. Password: choose one and share it privately with them.
4. Keep **Auto Confirm User** ticked, then **Create user**.

They sign in with just the username (`tanujrana`) and that password. Each person can change the
name shown to the team in **Settings → Team**.

The first account created becomes the admin. Only accounts created this way get access: anyone who
signs themselves up through the public API gets an inactive profile and sees nothing.

**Turn off public sign-ups** as a second lock: **Authentication → Sign In / Providers →
Allow new users to sign up → off**.

## Remove someone or reset a password

- **Remove (recommended):** Table Editor → `profiles` → set their `active` to `false`. They lose
  access immediately, and their past calls still show their name.
- **Delete completely:** Authentication → Users → the user → **Delete user**. Their past work then
  shows as "Someone".
- **Change password:** anyone can change their own in **Settings → Team → Change your password**.
- **Forgot password:** the `@leadmate.local` addresses do not receive email. Set `active` to `false`
  on the old account and create a new one (for example `tanujrana2`), or ask Claude to reset it.

## What the team sees

- **Live sync:** changes appear on everyone's screen within a second or two. The dot in the top bar
  shows **Saved**, **Saving…** or **Offline · will sync**. Edits made offline are kept on the device
  and sent when the connection returns.
- **Who did what:** every call and message in a lead's history shows who logged it. Lead cards show
  who the lead is assigned to and who last changed it. **Settings → Team → Recent activity** lists
  the latest changes by everyone.
- **Assignment:** a new lead is assigned to whoever adds it. Change it in the lead's profile
  (**Assigned to**). The **Assigned to me** filter on People shows your open leads.
- **Today: My work / Whole team:** *My work* shows tasks for leads assigned to you or to nobody, plus
  your own to-dos. *Whole team* shows everything.
- **On a call:** while someone has a call form open for a lead, everyone sees "📞 Name on call" on
  that lead, and anyone opening the same lead is warned.
- **Call scripts** say the signed-in caller's name ("Tanuj this side from MedCortico").
- **Two people editing the same lead** at once: each person's changed fields are kept, and calls
  logged by both are all kept. If both change the very same field, the later save wins.

## What changed for safety

- **Start fresh** and **Load demo data** are hidden when signed in: they would erase everyone's data.
- **Import** adds or updates leads from a backup file and never deletes anything.
- **Deleted** leads and tasks are soft-deleted in the database (`deleted = true`), so they can be
  restored from the Table Editor.
- **Signing out** removes the team's data from that browser.

## Moving existing data in

The first person to sign in on a device that already has LeadMate data is asked whether to upload
it. Data that existed before the team workspace has no "who" attached.

## Running LeadMate without the team workspace

Delete `team-config.js` (or empty its `url`) and LeadMate works as the original single-device app.

## Technical notes

- **Tables:** `leads` and `tasks` hold one row per record, with the app's object in `data`, a
  `version` number and `updated_by`. `workspace` holds the shared settings. `profiles` holds the team
  members. `activity` is the change log, written by a trigger.
- **Access:** row level security allows only active team members. There is no anonymous access, and
  clients cannot hard-delete anything.
- **Saving:** `save_records` writes only when the version the client last saw is still current. On a
  conflict, the client merges field by field and retries.
- **Live updates:** Supabase Realtime sends row changes; the "on a call" status uses Realtime
  presence.
