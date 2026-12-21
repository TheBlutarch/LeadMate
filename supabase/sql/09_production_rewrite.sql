-- =============================================================================
-- LeadMate 09 — production rewrite
--
-- Run ONCE in the Supabase SQL editor after the baseline scripts 01–08
-- (supabase/sql/baseline, without the optional 05 seed data). Written for an
-- empty database: it does not convert existing lead rows. Safe to re-run.
-- Runs in a single transaction: if anything fails, nothing is changed.
-- If 10_whatsapp_templates_campaigns.sql has been applied, re-run it right
-- after re-running this file (this file recreates functions 10 changes).
--
-- What it does
--   1. Helpers: current_org_id(), is_org_admin(), normalize_phone().
--   2. Adds the fields the current LeadMate app uses (contacts, call answers,
--      outcomes, task times/templates, demos, billing, scripts, templates).
--   3. Lead statuses use the app's values: new, follow-up, demo, paid,
--      no-response, not-interested, cant-afford, do-not-call.
--   4. Replaces ALL row level security policies. The baseline policies on
--      `users` query `users` (infinite recursion), let any member promote
--      themselves to admin, and expose every invitation token to anyone.
--   5. Recreates the views with security_invoker (they bypassed RLS).
--   6. Fixes get_next_optimal_send_time(), which ignored the org timezone
--      (6 PM "Asia/Kolkata" was computed as 6 PM UTC = 11:30 PM IST).
--   7. New tables: intake_settings, form_submissions.
--   8. RPCs: apply_changeset (atomic app writes), claim_membership,
--      invite_member, admin_update_member, ingest_form_lead (backend only).
--   9. Adds leads/tasks/interactions/whatsapp_messages to Realtime.
-- =============================================================================

begin;

-- -----------------------------------------------------------------------------
-- 1. Helper functions
-- -----------------------------------------------------------------------------

-- SECURITY DEFINER so RLS policies can look up the caller's organization
-- without re-entering the users table's own policies (no recursion).
create or replace function public.current_org_id()
returns uuid
language sql stable security definer
set search_path = public, pg_temp
as $$
  select organization_id from public.users
  where id = auth.uid() and is_active
$$;

create or replace function public.is_org_admin()
returns boolean
language sql stable security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.users
    where id = auth.uid() and is_active and role = 'admin'
  )
$$;

-- Same rules as the app: "+…" kept as is, "00…" is international,
-- an 11-digit number starting with 0 drops the 0, and a 10-digit number
-- gets the default country code. Returns E.164-style "+<digits>" or NULL.
create or replace function public.normalize_phone(p_raw text, p_country_code text default '91')
returns text
language plpgsql immutable
set search_path = public, pg_temp
as $$
declare
  v_plus boolean;
  v_digits text;
  v_cc text := regexp_replace(coalesce(p_country_code, ''), '\D', '', 'g');
begin
  if p_raw is null or btrim(p_raw) = '' then
    return null;
  end if;
  v_plus := btrim(p_raw) like '+%';
  v_digits := regexp_replace(p_raw, '\D', '', 'g');
  if v_digits = '' then
    return null;
  end if;
  if v_digits like '00%' then
    v_digits := substr(v_digits, 3);
    v_plus := true;
  end if;
  if not v_plus then
    if length(v_digits) = 11 and v_digits like '0%' then
      v_digits := substr(v_digits, 2);
    end if;
    if length(v_digits) = 10 and v_cc <> '' then
      v_digits := v_cc || v_digits;
    end if;
  end if;
  return '+' || v_digits;
end
$$;

-- -----------------------------------------------------------------------------
-- 2. Schema additions
-- -----------------------------------------------------------------------------

-- organizations: shared workspace settings (were localStorage in the prototype)
alter table public.organizations
  add column if not exists scripts   jsonb not null default '{}'::jsonb,  -- edited SAY blocks, keyed by script id
  add column if not exists templates jsonb not null default '{}'::jsonb,  -- edited text templates, keyed by template id
  add column if not exists settings  jsonb not null default '{}'::jsonb;  -- {"countryCode":"91","reengageDays":90}

-- users: mark non-human accounts (the form intake system user)
alter table public.users
  add column if not exists is_system boolean not null default false;

-- leads
alter table public.leads
  add column if not exists phone             text,
  add column if not exists instagram         text,
  add column if not exists email             text,
  add column if not exists specialty         text,
  add column if not exists location          text,
  add column if not exists source            text not null default 'manual',
  add column if not exists form_data         jsonb,                              -- full parsed form submission
  add column if not exists profile           jsonb not null default '{}'::jsonb, -- latest call answers: setup, content, planning, duration, followers…
  add column if not exists product_interests jsonb not null default '{}'::jsonb,
  add column if not exists next_action_date  date,
  add column if not exists next_action_time  time,
  add column if not exists status_changed_at timestamptz,
  add column if not exists demo_status       text,   -- active | feedback_due | feedback_done | paid | not-interested
  add column if not exists demo_stage        text,   -- requested | delivered | approved | production
  add column if not exists demo_date         date,   -- feedback call date
  add column if not exists demo_note         text,
  add column if not exists is_client         boolean not null default false,  -- paying AND billing recorded
  add column if not exists services          text,
  add column if not exists one_time_amount   numeric(12,2),
  add column if not exists monthly_amount    numeric(12,2),
  add column if not exists months_paid       integer,
  add column if not exists plan_months       integer;

-- A lead may be known only by name at first (the app allows it).
-- `contact` is derived from phone/instagram/email by the leads_before_write trigger.
alter table public.leads alter column contact drop not null;

-- Statuses: the values the app uses. Rows written with the baseline's values
-- (active / converted / dnc / paused, or anything else) are converted first.
alter table public.leads drop constraint if exists leads_status_check;
update public.leads set status = case status
    when 'active'    then 'new'
    when 'converted' then 'paid'
    when 'dnc'       then 'do-not-call'
    when 'paused'    then 'no-response'
    else 'new' end
  where status is null
     or status not in ('new','follow-up','demo','paid','no-response','not-interested','cant-afford','do-not-call');
alter table public.leads alter column status set default 'new';
alter table public.leads add constraint leads_status_check check (status in
  ('new','follow-up','demo','paid','no-response','not-interested','cant-afford','do-not-call'));

alter table public.leads drop constraint if exists leads_source_check;
alter table public.leads add constraint leads_source_check check (source in ('manual','opnforms','import'));
alter table public.leads drop constraint if exists leads_demo_stage_check;
alter table public.leads add constraint leads_demo_stage_check
  check (demo_stage is null or demo_stage in ('requested','delivered','approved','production'));

create index if not exists idx_leads_org_status on public.leads (organization_id, status);
create index if not exists idx_leads_org_phone  on public.leads (organization_id, phone) where phone is not null;
create index if not exists idx_leads_org_email  on public.leads (organization_id, lower(email)) where email is not null;

-- Contact uniqueness (baseline 01 creates this; make sure it exists).
create unique index if not exists idx_leads_org_contact_unique on public.leads (organization_id, lower(contact));

-- interactions
alter table public.interactions
  add column if not exists outcome          text,
  add column if not exists data             jsonb not null default '{}'::jsonb,  -- every answer recorded on the call/message form
  add column if not exists next_action_date date,
  add column if not exists next_action_time time;

-- tasks
alter table public.tasks
  add column if not exists due_time         time,
  add column if not exists template         text,     -- text template id (checkin, payment, nudge, reengage…)
  add column if not exists attempt          integer not null default 1,  -- text n of 3
  add column if not exists is_reengage      boolean not null default false,
  add column if not exists is_demo_feedback boolean not null default false,
  add column if not exists is_renewal       boolean not null default false,
  add column if not exists meta             jsonb not null default '{}'::jsonb;  -- vars, sent_on, sent_message, text_logged…
alter table public.tasks drop constraint if exists tasks_type_check;
alter table public.tasks add constraint tasks_type_check check (type in
  ('call','text','reply_check','general','deliver_demo','ai_review','dm','text_feedback')) not valid;
create index if not exists idx_tasks_org_open  on public.tasks (organization_id, due_date) where not is_done;
create index if not exists idx_tasks_lead_open on public.tasks (lead_id) where not is_done;

-- whatsapp_messages: tag the automatic first message so it is queued only once per lead.
alter table public.whatsapp_messages add column if not exists purpose text;
create unique index if not exists idx_whatsapp_messages_initial_once
  on public.whatsapp_messages (lead_id)
  where purpose = 'initial_outreach' and status <> 'cancelled';

-- Org timezone defaults to India for orgs that never configured sending.
insert into public.whatsapp_send_preferences (organization_id, preferred_start_hour, preferred_end_hour, timezone)
select o.id, 18, 20, 'Asia/Kolkata'
from public.organizations o
where not exists (select 1 from public.whatsapp_send_preferences p where p.organization_id = o.id);

-- -----------------------------------------------------------------------------
-- 3. New tables
-- -----------------------------------------------------------------------------

-- How website-form leads enter each organization.
create table if not exists public.intake_settings (
  organization_id           uuid primary key references public.organizations(id) on delete cascade,
  default_assignee_id       uuid not null references public.users(id),
  system_user_id            uuid not null references public.users(id),
  follow_up_days            integer not null default 0 check (follow_up_days between 0 and 30),  -- first call due today + N
  default_country_code      text not null default '91',
  initial_message_enabled   boolean not null default true,
  initial_template_name     text,                                           -- approved Meta template; NULL = don't queue
  initial_template_language text not null default 'en',
  initial_template_params   jsonb not null default '["first_name"]'::jsonb, -- body {{1}}, {{2}}… in order
  created_at                timestamptz not null default now(),
  updated_at                timestamptz not null default now()
);

-- Every raw form submission, for audit, idempotency and replay.
create table if not exists public.form_submissions (
  id              uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  source          text not null default 'opnforms',
  form_id         text,
  submission_id   text not null,
  submitted_at    timestamptz,
  payload         jsonb not null,
  status          text not null default 'received' check (status in ('received','processed','duplicate')),
  lead_id         uuid references public.leads(id) on delete set null,
  received_at     timestamptz not null default now(),
  processed_at    timestamptz,
  unique (source, submission_id)
);
create index if not exists idx_form_submissions_org on public.form_submissions (organization_id, received_at desc);

drop trigger if exists update_intake_settings_updated_at on public.intake_settings;
create trigger update_intake_settings_updated_at
  before update on public.intake_settings
  for each row execute function public.update_updated_at_column();

-- -----------------------------------------------------------------------------
-- 4. Triggers
-- -----------------------------------------------------------------------------

-- Keep `contact` (the unique primary identifier), status_changed_at and
-- converted_at consistent no matter who writes the row.
create or replace function public.leads_before_write()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  new.phone     := nullif(btrim(new.phone), '');
  new.instagram := nullif(btrim(new.instagram), '');
  new.email     := nullif(lower(btrim(new.email)), '');
  new.contact   := coalesce(new.phone, new.instagram, new.email, nullif(btrim(new.contact), ''));
  if tg_op = 'INSERT' then
    new.status_changed_at := coalesce(new.status_changed_at, now());
  elsif new.status is distinct from old.status then
    new.status_changed_at := now();
  end if;
  if new.status = 'paid' and new.converted_at is null then
    new.converted_at := now();
  end if;
  return new;
end
$$;
drop trigger if exists leads_before_write on public.leads;
create trigger leads_before_write
  before insert or update on public.leads
  for each row execute function public.leads_before_write();

-- Activity log writes run as the table owner: clients may not write the log directly.
create or replace function public.log_lead_activity()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_actor uuid := coalesce(auth.uid(), new.created_by);
begin
  if not exists (select 1 from public.users where id = v_actor) then
    v_actor := new.created_by;
  end if;
  if tg_op = 'INSERT' then
    insert into public.activity_log (organization_id, user_id, entity_type, entity_id, action, description)
    values (new.organization_id, new.created_by, 'lead', new.id, 'created',
            'Created lead: ' || new.name || case when new.source <> 'manual' then ' (' || new.source || ')' else '' end);
    return new;
  end if;
  if new.status is distinct from old.status then
    insert into public.activity_log (organization_id, user_id, entity_type, entity_id, action, changes, description)
    values (new.organization_id, v_actor, 'lead', new.id, 'status_changed',
            jsonb_build_object('field', 'status', 'old_value', old.status, 'new_value', new.status),
            'Changed ' || new.name || ' status to ' || new.status);
  end if;
  if new.assigned_to is distinct from old.assigned_to then
    insert into public.activity_log (organization_id, user_id, entity_type, entity_id, action, changes, description)
    values (new.organization_id, v_actor, 'lead', new.id, 'assigned',
            jsonb_build_object('field', 'assigned_to', 'old_value', old.assigned_to, 'new_value', new.assigned_to),
            'Reassigned ' || new.name);
  end if;
  return new;
end
$$;

create or replace function public.update_lead_last_interaction()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $$
begin
  update public.leads set last_interaction_at = new.created_at where id = new.lead_id;
  return new;
end
$$;

create or replace function public.log_interaction_activity()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare v_name text;
begin
  select name into v_name from public.leads where id = new.lead_id;
  insert into public.activity_log (organization_id, user_id, entity_type, entity_id, action, changes, description)
  values (new.organization_id, new.user_id, 'interaction', new.id, 'logged',
          jsonb_build_object('lead_id', new.lead_id, 'kind', new.kind, 'outcome', new.outcome),
          'Logged ' || replace(new.kind, '_', ' ') || ' with ' || coalesce(v_name, 'a lead')
            || coalesce(' · ' || new.outcome, ''));
  return new;
end
$$;
drop trigger if exists log_interaction_changes on public.interactions;
create trigger log_interaction_changes
  after insert on public.interactions
  for each row execute function public.log_interaction_activity();

create or replace function public.log_whatsapp_message_activity()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_lead_name text;
  v_user_id uuid;
begin
  select name, coalesce(new.user_id, auth.uid(), assigned_to) into v_lead_name, v_user_id
    from public.leads where id = new.lead_id;
  if tg_op = 'INSERT' then
    insert into public.activity_log (organization_id, user_id, entity_type, entity_id, action, description)
    values (new.organization_id, v_user_id, 'whatsapp_message', new.id, 'message_created',
            'WhatsApp message queued for ' || coalesce(v_lead_name, 'a lead'));
  elsif new.status is distinct from old.status then
    insert into public.activity_log (organization_id, user_id, entity_type, entity_id, action, changes, description)
    values (new.organization_id, v_user_id, 'whatsapp_message', new.id,
            case when new.status = 'failed' then 'message_failed' else 'status_changed' end,
            jsonb_build_object('field', 'status', 'old_value', old.status, 'new_value', new.status,
                               'error_code', new.error_code, 'error_message', new.error_message,
                               'retry_count', new.retry_count, 'lead_name', v_lead_name),
            'WhatsApp message ' || new.status || ' for ' || coalesce(v_lead_name, 'a lead')
              || coalesce(': ' || new.error_message, ''));
  end if;
  return new;
end
$$;

-- -----------------------------------------------------------------------------
-- 5. Sending window (timezone fix)
-- -----------------------------------------------------------------------------

-- Next moment inside the org's sending window, computed in the org's own
-- timezone. Inside the window → p_base_time itself. Before it → today's start.
-- After it (or on a disallowed day) → the next allowed day's start.
create or replace function public.get_next_optimal_send_time(
  p_organization_id uuid,
  p_base_time timestamptz default now()
)
returns timestamptz
language plpgsql stable
set search_path = public, pg_temp
as $$
declare
  v_start integer := 18;
  v_end   integer := 20;
  v_tz    text := 'Asia/Kolkata';
  v_days  integer[];
  v_local timestamp;
  v_day   date;
  v_i     integer;
begin
  select preferred_start_hour, preferred_end_hour, timezone, allowed_days
    into v_start, v_end, v_tz, v_days
    from public.whatsapp_send_preferences
   where organization_id = p_organization_id;
  if not found then
    v_start := 18; v_end := 20; v_tz := 'Asia/Kolkata'; v_days := null;
  end if;
  if v_days is not null and cardinality(v_days) = 0 then
    v_days := null;
  end if;

  v_local := p_base_time at time zone v_tz;
  v_day := v_local::date;

  for v_i in 0..7 loop
    if v_days is null or extract(dow from (v_day + v_i))::integer = any (v_days) then
      if v_i = 0 then
        if v_local < v_day + make_interval(hours => v_start) then
          return (v_day + make_interval(hours => v_start)) at time zone v_tz;
        elsif v_local < v_day + make_interval(hours => v_end) then
          return p_base_time;
        end if;
      else
        return ((v_day + v_i) + make_interval(hours => v_start)) at time zone v_tz;
      end if;
    end if;
  end loop;
  return p_base_time;
end
$$;

-- -----------------------------------------------------------------------------
-- 6. Views (respect the caller's RLS)
-- -----------------------------------------------------------------------------

drop view if exists public.daily_task_view;
drop view if exists public.user_task_summary;
drop view if exists public.lead_interaction_stats;

-- Correlated counts: the baseline joined leads AND tasks per user, which
-- multiplied task counts by the number of leads.
create view public.user_task_summary with (security_invoker = true) as
select
  u.id as user_id,
  u.full_name,
  u.organization_id,
  (select count(*) from public.leads l where l.assigned_to = u.id
     and l.status in ('new','follow-up','demo','no-response')) as active_leads,
  (select count(*) from public.leads l where l.assigned_to = u.id and l.status = 'paid') as converted_leads,
  (select count(*) from public.tasks t where t.user_id = u.id and not t.is_done
     and t.due_date <= current_date) as due_tasks,
  (select count(*) from public.tasks t where t.user_id = u.id and not t.is_done
     and t.due_date < current_date) as overdue_tasks
from public.users u
where u.is_active and not u.is_system;

create view public.daily_task_view with (security_invoker = true) as
select
  t.*,
  l.name as lead_name,
  l.contact as lead_contact,
  l.status as lead_status,
  u.full_name as assigned_user
from public.tasks t
left join public.leads l on l.id = t.lead_id
left join public.users u on u.id = t.user_id
where not t.is_done
  and t.due_date <= current_date
  and (l.id is null
       or l.status not in ('not-interested','cant-afford','do-not-call')
       or (t.is_reengage and l.status <> 'do-not-call'));

-- Per-lead call/message counts for the People list.
create view public.lead_interaction_stats with (security_invoker = true) as
select
  i.lead_id,
  count(*) filter (where i.kind in ('cold_call','booked_call','follow_up_call','call')) as calls,
  count(*) filter (where i.kind in ('message','text_sent','dm','whatsapp_auto'))       as messages,
  max(i.created_at) as last_at
from public.interactions i
group by i.lead_id;

-- -----------------------------------------------------------------------------
-- 7. Row level security — replace every policy
-- -----------------------------------------------------------------------------

alter table public.organizations             enable row level security;
alter table public.users                     enable row level security;
alter table public.leads                     enable row level security;
alter table public.interactions              enable row level security;
alter table public.tasks                     enable row level security;
alter table public.activity_log              enable row level security;
alter table public.invitations               enable row level security;
alter table public.whatsapp_messages         enable row level security;
alter table public.whatsapp_webhook_events   enable row level security;
alter table public.whatsapp_send_preferences enable row level security;
alter table public.intake_settings           enable row level security;
alter table public.form_submissions          enable row level security;

do $$
declare r record;
begin
  for r in
    select schemaname, tablename, policyname from pg_policies
    where schemaname = 'public' and tablename in (
      'organizations','users','leads','interactions','tasks','activity_log','invitations',
      'whatsapp_messages','whatsapp_webhook_events','whatsapp_send_preferences',
      'intake_settings','form_submissions')
  loop
    execute format('drop policy %I on %I.%I', r.policyname, r.schemaname, r.tablename);
  end loop;
end $$;

-- organizations: members read; members edit shared settings (column grants below).
create policy org_select on public.organizations for select to authenticated
  using (id = public.current_org_id());
create policy org_update on public.organizations for update to authenticated
  using (id = public.current_org_id()) with check (id = public.current_org_id());

-- users: members see their org; each person edits only their own name/avatar
-- (column grants below). Role/active changes go through admin_update_member().
create policy users_select on public.users for select to authenticated
  using (organization_id = public.current_org_id());
create policy users_update_self on public.users for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

-- leads: shared across the org; only admins delete.
create policy leads_select on public.leads for select to authenticated
  using (organization_id = public.current_org_id());
create policy leads_insert on public.leads for insert to authenticated
  with check (organization_id = public.current_org_id()
              and exists (select 1 from public.users u
                          where u.id = assigned_to and u.organization_id = public.current_org_id()));
create policy leads_update on public.leads for update to authenticated
  using (organization_id = public.current_org_id())
  with check (organization_id = public.current_org_id()
              and exists (select 1 from public.users u
                          where u.id = assigned_to and u.organization_id = public.current_org_id()));
create policy leads_delete on public.leads for delete to authenticated
  using (organization_id = public.current_org_id() and public.is_org_admin());

-- interactions: append-only history; authors may correct their own notes.
create policy interactions_select on public.interactions for select to authenticated
  using (organization_id = public.current_org_id());
create policy interactions_insert on public.interactions for insert to authenticated
  with check (organization_id = public.current_org_id() and user_id = auth.uid());
create policy interactions_update_own on public.interactions for update to authenticated
  using (organization_id = public.current_org_id() and user_id = auth.uid())
  with check (organization_id = public.current_org_id() and user_id = auth.uid());

-- tasks
create policy tasks_select on public.tasks for select to authenticated
  using (organization_id = public.current_org_id());
create policy tasks_insert on public.tasks for insert to authenticated
  with check (organization_id = public.current_org_id());
create policy tasks_update on public.tasks for update to authenticated
  using (organization_id = public.current_org_id())
  with check (organization_id = public.current_org_id());
create policy tasks_delete on public.tasks for delete to authenticated
  using (organization_id = public.current_org_id() and (user_id = auth.uid() or public.is_org_admin()));

-- activity_log: read-only for clients (written by SECURITY DEFINER triggers).
create policy activity_select on public.activity_log for select to authenticated
  using (organization_id = public.current_org_id());

-- invitations: admins only. Acceptance happens in claim_membership().
create policy invitations_admin_select on public.invitations for select to authenticated
  using (organization_id = public.current_org_id() and public.is_org_admin());
create policy invitations_admin_delete on public.invitations for delete to authenticated
  using (organization_id = public.current_org_id() and public.is_org_admin());

-- whatsapp_messages: members read; members may cancel a still-scheduled message.
create policy wa_messages_select on public.whatsapp_messages for select to authenticated
  using (organization_id = public.current_org_id());
create policy wa_messages_cancel on public.whatsapp_messages for update to authenticated
  using (organization_id = public.current_org_id() and status = 'scheduled')
  with check (organization_id = public.current_org_id() and status = 'cancelled');

-- whatsapp_webhook_events / form_submissions: admins read; only the backend writes.
create policy wa_events_admin_select on public.whatsapp_webhook_events for select to authenticated
  using (organization_id = public.current_org_id() and public.is_org_admin());
create policy form_submissions_admin_select on public.form_submissions for select to authenticated
  using (organization_id = public.current_org_id() and public.is_org_admin());

-- send preferences / intake settings: members read, admins change.
create policy wa_prefs_select on public.whatsapp_send_preferences for select to authenticated
  using (organization_id = public.current_org_id());
create policy wa_prefs_admin_write on public.whatsapp_send_preferences for all to authenticated
  using (organization_id = public.current_org_id() and public.is_org_admin())
  with check (organization_id = public.current_org_id() and public.is_org_admin());
create policy intake_select on public.intake_settings for select to authenticated
  using (organization_id = public.current_org_id());
create policy intake_admin_write on public.intake_settings for all to authenticated
  using (organization_id = public.current_org_id() and public.is_org_admin())
  with check (organization_id = public.current_org_id() and public.is_org_admin());

-- Table/column privileges (RLS decides rows; grants decide columns).
revoke all on public.organizations, public.users, public.leads, public.interactions, public.tasks,
  public.activity_log, public.invitations, public.whatsapp_messages, public.whatsapp_webhook_events,
  public.whatsapp_send_preferences, public.intake_settings, public.form_submissions from anon;

revoke insert, update, delete on public.organizations from authenticated;
grant select on public.organizations to authenticated;
grant update (business_context, scripts, templates, settings) on public.organizations to authenticated;

revoke insert, update, delete on public.users from authenticated;
grant select on public.users to authenticated;
grant update (full_name, avatar_url, last_seen_at) on public.users to authenticated;

grant select, insert, update, delete on public.leads, public.tasks to authenticated;
revoke delete on public.interactions from authenticated;
grant select, insert, update on public.interactions to authenticated;

revoke insert, update, delete on public.activity_log from authenticated;
grant select on public.activity_log to authenticated;

revoke insert, update on public.invitations from authenticated;
grant select, delete on public.invitations to authenticated;

revoke insert, update, delete on public.whatsapp_messages from authenticated;
grant select on public.whatsapp_messages to authenticated;
grant update (status) on public.whatsapp_messages to authenticated;

revoke insert, update, delete on public.whatsapp_webhook_events, public.form_submissions from authenticated;
grant select on public.whatsapp_webhook_events, public.form_submissions to authenticated;

grant select, insert, update, delete on public.whatsapp_send_preferences, public.intake_settings to authenticated;

revoke all on public.user_task_summary, public.daily_task_view, public.lead_interaction_stats from anon;
grant select on public.user_task_summary, public.daily_task_view, public.lead_interaction_stats to authenticated;

-- -----------------------------------------------------------------------------
-- 8. RPCs
-- -----------------------------------------------------------------------------

-- Applies one user action atomically: e.g. "save a cold call" inserts the
-- interaction, updates the lead, closes old tasks and creates new ones — all
-- or nothing. Runs as the caller, so every row still passes RLS.
--
-- p_ops: [{"table":"leads|tasks|interactions","op":"insert|update|delete",
--          "id":"<uuid, update/delete>","row":{...columns...},
--          "on_conflict":"ignore" (insert only, optional)}]
create or replace function public.apply_changeset(p_ops jsonb)
returns integer
language plpgsql security invoker
set search_path = public, pg_temp
as $$
declare
  v_org     uuid := public.current_org_id();
  v_uid     uuid := auth.uid();
  v_op      jsonb;
  v_table   text;
  v_kind    text;
  v_row     jsonb;
  v_id      uuid;
  v_allowed text[];
  v_cols    text;
  v_vals    text;
  v_sets    text;
  v_n       integer;
  v_total   integer := 0;
begin
  if v_org is null then
    raise exception 'Your account is not an active member of an organization' using errcode = '42501';
  end if;
  if p_ops is null or jsonb_typeof(p_ops) <> 'array' then
    raise exception 'p_ops must be a JSON array' using errcode = '22023';
  end if;

  for v_op in select value from jsonb_array_elements(p_ops) loop
    v_table := v_op->>'table';
    v_kind  := v_op->>'op';
    v_row   := coalesce(v_op->'row', '{}'::jsonb);

    v_allowed := case v_table
      when 'leads' then array[
        'id','assigned_to','name','phone','instagram','email','interest','memory','status','specialty',
        'location','source','form_data','profile','product_interests','next_action_date','next_action_time',
        'demo_status','demo_stage','demo_date','demo_note','is_client','services','one_time_amount',
        'monthly_amount','months_paid','plan_months']
      when 'tasks' then array[
        'id','user_id','lead_id','type','title','note','due_date','due_time','ai_guidance','is_done',
        'closed_reason','completed_at','source_task_id','template','attempt','is_reengage',
        'is_demo_feedback','is_renewal','meta','daily_key']
      when 'interactions' then array[
        'id','lead_id','kind','summary','outcome','data','next_contact_via','next_action_date',
        'next_action_time','interaction_date']
      else null end;
    if v_allowed is null then
      raise exception 'apply_changeset: unsupported table %', coalesce(v_table, '(null)') using errcode = '22023';
    end if;

    if v_kind = 'insert' then
      -- Server-controlled columns.
      v_row := v_row || jsonb_build_object('organization_id', v_org);
      v_allowed := v_allowed || array['organization_id'];
      if v_table = 'leads' then
        v_row := jsonb_build_object('assigned_to', v_uid) || v_row || jsonb_build_object('created_by', v_uid);
        v_allowed := v_allowed || array['created_by'];
      elsif v_table = 'tasks' then
        v_row := jsonb_build_object('user_id', v_uid) || v_row;
      elsif v_table = 'interactions' then
        v_row := v_row || jsonb_build_object('user_id', v_uid);
        v_allowed := v_allowed || array['user_id'];
      end if;
      select string_agg(format('%I', k), ', '), string_agg(format('r.%I', k), ', ')
        into v_cols, v_vals
        from jsonb_object_keys(v_row) as k
       where k = any (v_allowed);
      execute format('insert into public.%I (%s) select %s from jsonb_populate_record(null::public.%I, $1) as r%s',
                     v_table, v_cols, v_vals, v_table,
                     case when v_op->>'on_conflict' = 'ignore' then ' on conflict (id) do nothing' else '' end)
        using v_row;
      get diagnostics v_n = row_count;

    elsif v_kind = 'update' then
      v_id := (v_op->>'id')::uuid;
      select string_agg(format('%I = r.%I', k, k), ', ')
        into v_sets
        from jsonb_object_keys(v_row) as k
       where k = any (v_allowed) and k <> 'id';
      if v_sets is null then
        continue;
      end if;
      execute format('update public.%I as t set %s from jsonb_populate_record(null::public.%I, $1) as r where t.id = $2',
                     v_table, v_sets, v_table)
        using v_row, v_id;
      get diagnostics v_n = row_count;
      if v_n = 0 then
        raise exception 'apply_changeset: % % not found or not permitted', v_table, v_id using errcode = 'P0002';
      end if;

    elsif v_kind = 'delete' then
      v_id := (v_op->>'id')::uuid;
      execute format('delete from public.%I where id = $1', v_table) using v_id;
      get diagnostics v_n = row_count;
      if v_n = 0 then
        raise exception 'apply_changeset: % % not found or not permitted', v_table, v_id using errcode = 'P0002';
      end if;

    else
      raise exception 'apply_changeset: unsupported op %', coalesce(v_kind, '(null)') using errcode = '22023';
    end if;

    v_total := v_total + v_n;
  end loop;
  return v_total;
end
$$;

-- Called by the app right after sign-in. Returns the caller's member row, or
-- NULL when they have no access. A pending, unexpired invitation for the
-- caller's VERIFIED email turns into a member row here.
drop function if exists public.claim_membership();
create or replace function public.claim_membership()
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_uid      uuid := auth.uid();
  v_email    text;
  v_verified boolean;
  v_meta     jsonb;
  v_app      jsonb;
  v_user     public.users;
  v_inv      public.invitations;
begin
  if v_uid is null then
    raise exception 'Not signed in' using errcode = '42501';
  end if;
  select lower(email), email_confirmed_at is not null, coalesce(raw_user_meta_data, '{}'::jsonb),
         coalesce(raw_app_meta_data, '{}'::jsonb)
    into v_email, v_verified, v_meta, v_app
    from auth.users where id = v_uid;

  select * into v_user from public.users where id = v_uid;
  if found then
    update public.users
       set last_seen_at = now(),
           avatar_url = coalesce(avatar_url, v_meta->>'avatar_url')
     where id = v_uid
     returning * into v_user;
    return case when v_user.is_active then to_jsonb(v_user) else null end;
  end if;

  if v_email is null or not v_verified then
    return null;
  end if;

  select * into v_inv from public.invitations
   where lower(email) = v_email and not is_accepted and expires_at > now()
   order by created_at desc limit 1;
  if not found then
    return null;
  end if;

  if exists (select 1 from public.users where lower(email) = v_email) then
    raise exception 'This email already belongs to another LeadMate account. Ask your admin.' using errcode = '23505';
  end if;

  insert into public.users (id, organization_id, email, full_name, avatar_url, google_id, role, last_seen_at)
  values (
    v_uid, v_inv.organization_id, v_email,
    coalesce(nullif(v_meta->>'full_name', ''), nullif(v_meta->>'name', ''), split_part(v_email, '@', 1)),
    v_meta->>'avatar_url',
    case when v_app->>'provider' = 'google' then coalesce(v_meta->>'provider_id', v_meta->>'sub') end,
    v_inv.role, now())
  returning * into v_user;

  update public.invitations set is_accepted = true, accepted_at = now() where id = v_inv.id;
  return to_jsonb(v_user);
end
$$;

-- Admin: invite someone by email. They join by signing in (Google or email)
-- with that address; no link needs to be clicked.
create or replace function public.invite_member(p_email text, p_role text default 'member')
returns public.invitations
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org   uuid := public.current_org_id();
  v_email text := lower(btrim(p_email));
  v_inv   public.invitations;
begin
  if not public.is_org_admin() then
    raise exception 'Only admins can invite people' using errcode = '42501';
  end if;
  if v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Enter a valid email address' using errcode = '22023';
  end if;
  if p_role not in ('admin', 'member') then
    raise exception 'Role must be admin or member' using errcode = '22023';
  end if;
  if exists (select 1 from public.users where lower(email) = v_email) then
    raise exception 'That email already has a LeadMate account' using errcode = '23505';
  end if;
  delete from public.invitations where organization_id = v_org and lower(email) = v_email and not is_accepted;
  insert into public.invitations (organization_id, invited_by, email, role, token, expires_at)
  values (v_org, auth.uid(), v_email, p_role,
          replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''),
          now() + interval '14 days')
  returning * into v_inv;
  return v_inv;
end
$$;

-- Admin: change someone's role or deactivate them (keeps their history).
create or replace function public.admin_update_member(p_user_id uuid, p_role text, p_is_active boolean)
returns public.users
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org  uuid := public.current_org_id();
  v_user public.users;
begin
  if not public.is_org_admin() then
    raise exception 'Only admins can change members' using errcode = '42501';
  end if;
  if p_role not in ('admin', 'member') then
    raise exception 'Role must be admin or member' using errcode = '22023';
  end if;
  select * into v_user from public.users where id = p_user_id and organization_id = v_org;
  if not found then
    raise exception 'Member not found' using errcode = 'P0002';
  end if;
  if (p_role <> 'admin' or not p_is_active)
     and v_user.role = 'admin' and v_user.is_active
     and not exists (select 1 from public.users
                     where organization_id = v_org and role = 'admin' and is_active and id <> p_user_id) then
    raise exception 'The organization needs at least one active admin' using errcode = '23514';
  end if;
  update public.users set role = p_role, is_active = p_is_active where id = p_user_id returning * into v_user;
  return v_user;
end
$$;

-- Backend only (service_role): turn one website-form submission into a lead,
-- its first call task and the automatic WhatsApp welcome message — atomically
-- and idempotently (the same submission_id is processed once).
-- Contract: docs/backend/opnforms-intake-service.md
create or replace function public.ingest_form_lead(p_payload jsonb)
returns jsonb
language plpgsql security invoker
set search_path = public, pg_temp
as $$
declare
  v_org        uuid := (p_payload->>'organization_id')::uuid;
  v_source     text := coalesce(nullif(p_payload->>'source', ''), 'opnforms');
  v_sub_id     text := nullif(p_payload->>'submission_id', '');
  v_lead       jsonb := coalesce(p_payload->'lead', '{}'::jsonb);
  v_form       jsonb := coalesce(p_payload->'form_data', '{}'::jsonb);
  v_cfg        public.intake_settings;
  v_tz         text;
  v_today      date;
  v_submission uuid;
  v_existing   public.form_submissions;
  v_name       text;
  v_phone      text;
  v_digits     text;
  v_email      text;
  v_lead_row   public.leads;
  v_lead_id    uuid;
  v_task_id    uuid;
  v_msg_id     uuid;
  v_send_at    timestamptz;
  v_status     text;
  v_summary    text;
  v_key        text;
  v_val        text;
  v_params     jsonb := '[]'::jsonb;
begin
  if v_org is null then
    raise exception 'organization_id is required' using errcode = '22023';
  end if;
  if v_sub_id is null then
    raise exception 'submission_id is required' using errcode = '22023';
  end if;
  select * into v_cfg from public.intake_settings where organization_id = v_org;
  if not found then
    raise exception 'Form intake is not configured for organization %', v_org using errcode = 'P0002';
  end if;

  -- Idempotency: one row per (source, submission_id).
  insert into public.form_submissions (organization_id, source, form_id, submission_id, submitted_at, payload)
  values (v_org, v_source, p_payload->>'form_id', v_sub_id,
          nullif(p_payload->>'submitted_at', '')::timestamptz,
          coalesce(p_payload->'raw', p_payload))
  on conflict (source, submission_id) do nothing
  returning id into v_submission;
  if v_submission is null then
    select * into v_existing from public.form_submissions where source = v_source and submission_id = v_sub_id;
    return jsonb_build_object('status', 'replayed', 'lead_id', v_existing.lead_id,
                              'submission_status', v_existing.status);
  end if;

  select coalesce(timezone, 'Asia/Kolkata') into v_tz
    from public.whatsapp_send_preferences where organization_id = v_org;
  v_tz := coalesce(v_tz, 'Asia/Kolkata');
  v_today := (now() at time zone v_tz)::date;

  v_name  := coalesce(nullif(btrim(v_lead->>'name'), ''), nullif(btrim(v_lead->>'contact_name'), ''),
                      nullif(btrim(v_lead->>'practice_name'), ''), 'Unnamed lead');
  v_phone := public.normalize_phone(v_lead->>'phone', v_cfg.default_country_code);
  v_digits := nullif(regexp_replace(coalesce(v_phone, ''), '\D', '', 'g'), '');
  v_email := nullif(lower(btrim(v_lead->>'email')), '');
  if v_phone is null and v_email is null then
    raise exception 'A phone number or email is required' using errcode = '22023';
  end if;

  -- Same person? Match on phone digits (last 10 when local numbers were stored without a code), then email.
  select * into v_lead_row from public.leads l
   where l.organization_id = v_org
     and (
       (v_digits is not null and (
          regexp_replace(coalesce(l.phone, l.contact, ''), '\D', '', 'g') = v_digits
          or (length(v_digits) >= 10 and length(regexp_replace(coalesce(l.phone, l.contact, ''), '\D', '', 'g')) >= 10
              and right(regexp_replace(coalesce(l.phone, l.contact, ''), '\D', '', 'g'), 10) = right(v_digits, 10))))
       or (v_email is not null and lower(l.email) = v_email)
     )
   order by l.created_at
   limit 1;

  if found then
    -- Known lead submitted again: log it, refresh form data, fill blanks, reopen if it had gone cold.
    v_lead_id := v_lead_row.id;
    v_status := 'duplicate';
    update public.leads set
        form_data = v_form,
        email     = coalesce(email, v_email),
        phone     = coalesce(phone, v_phone),
        instagram = coalesce(instagram, nullif(btrim(v_lead->>'instagram'), '')),
        specialty = coalesce(specialty, nullif(btrim(v_lead->>'specialty'), '')),
        location  = coalesce(location, nullif(btrim(v_lead->>'location'), '')),
        interest  = coalesce(interest, nullif(btrim(v_lead->>'interest'), '')),
        status    = case when status in ('not-interested','cant-afford','no-response') then 'follow-up' else status end
      where id = v_lead_id
      returning * into v_lead_row;
    insert into public.interactions (lead_id, user_id, organization_id, kind, summary, data, interaction_date)
    values (v_lead_id, v_cfg.system_user_id, v_org, 'form_submission',
            'Submitted the website form again' || coalesce(' · ' || nullif(btrim(v_lead->>'interest'), ''), ''),
            jsonb_build_object('source', v_source, 'submission_id', v_sub_id, 'form', v_form),
            v_today);
    if v_lead_row.status in ('new','follow-up','demo','no-response')
       and not exists (select 1 from public.tasks where lead_id = v_lead_id and not is_done and type = 'call') then
      insert into public.tasks (organization_id, user_id, lead_id, type, title, note, due_date)
      values (v_org, v_lead_row.assigned_to, v_lead_id, 'call', 'Call ' || v_lead_row.name,
              'Submitted the website form again.', v_today)
      returning id into v_task_id;
    end if;
  else
    v_status := 'created';
    v_summary := 'Website form submission'
      || coalesce(' · ' || nullif(btrim(v_lead->>'practice_name'), ''), '')
      || coalesce(' · interested in ' || nullif(btrim(v_lead->>'interest'), ''), '') || '.';
    insert into public.leads (organization_id, assigned_to, created_by, name, phone, email, instagram,
                              interest, specialty, location, memory, source, form_data, status)
    values (v_org, v_cfg.default_assignee_id, v_cfg.system_user_id, v_name, v_phone, v_email,
            nullif(btrim(v_lead->>'instagram'), ''), nullif(btrim(v_lead->>'interest'), ''),
            nullif(btrim(v_lead->>'specialty'), ''), nullif(btrim(v_lead->>'location'), ''),
            nullif(btrim(v_lead->>'notes'), ''), v_source, v_form, 'new')
    returning * into v_lead_row;
    v_lead_id := v_lead_row.id;
    insert into public.interactions (lead_id, user_id, organization_id, kind, summary, data, interaction_date)
    values (v_lead_id, v_cfg.system_user_id, v_org, 'form_submission', v_summary,
            jsonb_build_object('source', v_source, 'submission_id', v_sub_id, 'form', v_form),
            v_today);
    insert into public.tasks (organization_id, user_id, lead_id, type, title, note, due_date)
    values (v_org, v_cfg.default_assignee_id, v_lead_id, 'call', 'Call ' || v_name,
            'New website enquiry' || coalesce(' · ' || nullif(btrim(v_lead->>'interest'), ''), '') || '.',
            v_today + v_cfg.follow_up_days)
    returning id into v_task_id;
  end if;

  -- Queue the first WhatsApp template once per lead, in the next sending window.
  if v_cfg.initial_message_enabled
     and v_cfg.initial_template_name is not null
     and v_digits is not null
     and v_lead_row.status <> 'do-not-call' then
    for v_key in select jsonb_array_elements_text(v_cfg.initial_template_params) loop
      v_val := case v_key
        when 'name'          then v_lead_row.name
        when 'first_name'    then split_part(regexp_replace(
                                    coalesce(nullif(btrim(v_lead->>'contact_name'), ''), btrim(v_lead_row.name)),
                                    '^(dr|mr|mrs|ms)\.?\s+', '', 'i'), ' ', 1)
        when 'contact_name'  then coalesce(nullif(btrim(v_lead->>'contact_name'), ''), v_lead_row.name)
        when 'practice_name' then coalesce(nullif(btrim(v_lead->>'practice_name'), ''), v_lead_row.name)
        when 'interest'      then coalesce(v_lead_row.interest, 'Online OPD')
        else coalesce(nullif(btrim(v_lead->>v_key), ''), nullif(btrim(v_form->>v_key), ''))
      end;
      v_params := v_params || jsonb_build_array(jsonb_build_object('type', 'text', 'text', coalesce(nullif(v_val, ''), 'Doctor')));
    end loop;
    v_send_at := public.get_next_optimal_send_time(v_org, now());
    insert into public.whatsapp_messages (organization_id, lead_id, user_id, recipient_phone, message_type,
                                          template_name, content, status, scheduled_at, purpose)
    values (v_org, v_lead_id, v_cfg.system_user_id, v_phone, 'template', v_cfg.initial_template_name,
            jsonb_build_object('template', jsonb_build_object(
              'name', v_cfg.initial_template_name,
              'language', jsonb_build_object('code', v_cfg.initial_template_language),
              'components', case when jsonb_array_length(v_params) > 0
                then jsonb_build_array(jsonb_build_object('type', 'body', 'parameters', v_params))
                else '[]'::jsonb end)),
            'scheduled', v_send_at, 'initial_outreach')
    on conflict do nothing
    returning id into v_msg_id;
  end if;

  update public.form_submissions
     set status = case when v_status = 'created' then 'processed' else 'duplicate' end,
         lead_id = v_lead_id, processed_at = now()
   where id = v_submission;

  return jsonb_build_object(
    'status', v_status,
    'lead_id', v_lead_id,
    'task_id', v_task_id,
    'message_id', v_msg_id,
    'message_scheduled_at', case when v_msg_id is not null then v_send_at end);
end
$$;

-- Function privileges: Supabase grants EXECUTE to everyone by default.
revoke execute on function public.current_org_id()                        from public, anon;
revoke execute on function public.is_org_admin()                          from public, anon;
revoke execute on function public.apply_changeset(jsonb)                  from public, anon;
revoke execute on function public.claim_membership()                      from public, anon;
revoke execute on function public.invite_member(text, text)               from public, anon;
revoke execute on function public.admin_update_member(uuid, text, boolean) from public, anon;
revoke execute on function public.ingest_form_lead(jsonb)                 from public, anon, authenticated;
revoke execute on function public.get_next_optimal_send_time(uuid, timestamptz) from public, anon;

grant execute on function public.current_org_id()                        to authenticated, service_role;
grant execute on function public.is_org_admin()                          to authenticated, service_role;
grant execute on function public.apply_changeset(jsonb)                  to authenticated;
grant execute on function public.claim_membership()                      to authenticated;
grant execute on function public.invite_member(text, text)               to authenticated;
grant execute on function public.admin_update_member(uuid, text, boolean) to authenticated;
grant execute on function public.ingest_form_lead(jsonb)                 to service_role;
grant execute on function public.get_next_optimal_send_time(uuid, timestamptz) to authenticated, service_role;
grant execute on function public.normalize_phone(text, text)             to authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 9. Realtime: push row changes to signed-in clients (RLS still applies)
-- -----------------------------------------------------------------------------
do $$
declare t text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach t in array array['leads', 'tasks', 'interactions', 'whatsapp_messages'] loop
      if not exists (select 1 from pg_publication_tables
                     where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
        execute format('alter publication supabase_realtime add table public.%I', t);
      end if;
    end loop;
  end if;
end $$;

commit;
