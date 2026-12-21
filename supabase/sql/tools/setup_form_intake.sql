-- =============================================================================
-- LeadMate: turn on website-form intake (OpnForms → ingest_form_lead).
--
-- Run once in the SQL editor, after 09_production_rewrite.sql (and 10, if
-- applied) and after the
-- organization and its first admin exist. Deletes nothing; safe to re-run
-- (it never overwrites settings already saved in the app).
--
-- Creates the "MedCortico Bot" system user that form leads, WhatsApp replies
-- and opt-outs are credited to, the intake settings and (with migration 10)
-- the first-message automation. New leads go to the first admin, with a first
-- call due the next day. No WhatsApp message is sent until a template is
-- picked in the app: Settings → Website form & WhatsApp.
-- =============================================================================

do $$
declare
  org_name text := 'MedCortico';   -- ← organization name
  v_org    uuid;
  v_admin  uuid;
  v_system uuid;
begin
  select id into strict v_org from public.organizations where name = org_name;

  select id into v_admin from public.users
   where organization_id = v_org and role = 'admin' and is_active and not is_system
   order by created_at limit 1;
  if v_admin is null then
    raise exception 'Organization % has no active admin yet', org_name;
  end if;

  select id into v_system from public.users where organization_id = v_org and is_system limit 1;
  if v_system is null then
    insert into public.users (organization_id, email, full_name, role, is_system)
    values (v_org, 'website-form@leadmate.invalid', 'MedCortico Bot', 'member', true)
    returning id into v_system;
  end if;

  insert into public.intake_settings (organization_id, default_assignee_id, system_user_id, follow_up_days)
  values (v_org, v_admin, v_system, 1)
  on conflict (organization_id) do nothing;

  -- Migration 10: the (empty) first-message rule. Skipped on a database without 10.
  if to_regclass('public.whatsapp_automations') is not null then
    insert into public.whatsapp_automations (organization_id, trigger, template_id, enabled, created_by)
    values (v_org, 'form_lead_created', null, true, v_admin)
    on conflict (organization_id, trigger) do nothing;
  end if;
exception
  when no_data_found then raise exception 'No organization named %', org_name;
  when too_many_rows then raise exception 'More than one organization is named %', org_name;
end $$;

-- organization_id is the value for LEADMATE_TARGET_ORG_ID in the backend's .env.
select s.organization_id, o.name as organization, a.email as new_leads_go_to,
       s.follow_up_days, s.initial_template_name
from public.intake_settings s
join public.organizations o on o.id = s.organization_id
join public.users a on a.id = s.default_assignee_id;
