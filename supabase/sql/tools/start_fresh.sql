-- =============================================================================
-- LeadMate: start fresh with one admin.
--
-- ⚠ DELETES ALL LEADMATE DATA: organizations, members, leads, tasks,
-- interactions, activity, invitations, WhatsApp rows, form submissions.
-- Tables, functions and policies stay. Sign-in accounts (auth.users) stay.
-- Run AFTER 09_production_rewrite.sql. Never run once real data exists.
--
-- Fill in the admin's email (the account they signed in with) and the
-- organization name, then run the whole script. All or nothing.
-- =============================================================================

do $$
declare
  admin_email text := 'you@yourcompany.com';   -- ← the admin's sign-in email
  org_name    text := 'MedCortico';            -- ← organization name
  v_auth auth.users;
  v_org  uuid;
  t      text;
begin
  select * into v_auth from auth.users where lower(email) = lower(admin_email);
  if not found then
    raise exception 'No sign-in account for %. Sign in to the app once first, then re-run.', admin_email;
  end if;

  -- 1. Empty every LeadMate table.
  foreach t in array array['form_submissions', 'intake_settings', 'whatsapp_webhook_events', 'whatsapp_messages',
                           'whatsapp_send_preferences', 'activity_log', 'interactions', 'tasks', 'leads',
                           'invitations', 'users', 'organizations'] loop
    if to_regclass('public.' || t) is not null then
      execute format('truncate table public.%I cascade', t);
    end if;
  end loop;

  -- 2. The organization and its WhatsApp sending window (6–8 PM India time).
  insert into public.organizations (name, settings)
  values (org_name, '{"countryCode":"91","reengageDays":90}')
  returning id into v_org;
  insert into public.whatsapp_send_preferences (organization_id, preferred_start_hour, preferred_end_hour, timezone)
  values (v_org, 18, 20, 'Asia/Kolkata');

  -- 3. The admin.
  insert into public.users (id, organization_id, email, full_name, avatar_url, role)
  values (v_auth.id, v_org, lower(v_auth.email),
          coalesce(v_auth.raw_user_meta_data->>'full_name', v_auth.raw_user_meta_data->>'name', split_part(v_auth.email, '@', 1)),
          v_auth.raw_user_meta_data->>'avatar_url', 'admin');

  raise notice 'Fresh start: % is admin of %', v_auth.email, org_name;
end $$;

-- Check
select u.email, u.full_name, u.role, o.name as organization, (select count(*) from public.leads) as leads
from public.users u join public.organizations o on o.id = u.organization_id;
