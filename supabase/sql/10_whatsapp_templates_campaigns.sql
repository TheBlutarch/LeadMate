-- =============================================================================
-- LeadMate 10 — WhatsApp templates, automations, campaigns and replies
--
-- Run ONCE in the Supabase SQL editor after 09_production_rewrite.sql.
-- Safe to re-run. Runs in a single transaction: if anything fails, nothing is
-- changed. Additive: the legacy welcome message (intake_settings.initial_*)
-- keeps working until an admin picks a synced template.
--
-- If you ever re-run 09, re-run 10 right after it: 09 recreates
-- ingest_form_lead(), log_lead_activity() and tasks_type_check without the
-- changes below.
--
-- Design and contract: docs/whatsapp-templates-campaigns.md (§3 is shared with
-- the backend's docs/leadmate-whatsapp.md).
--
-- What it does
--   1. Tables: whatsapp_auto_fields, whatsapp_templates, whatsapp_automations,
--      whatsapp_campaigns, whatsapp_sync_requests; new whatsapp_messages columns.
--   2. Internal helpers: slot derivation, value validation and the single fill
--      function build_whatsapp_template().
--   3. Backend RPCs (service_role): C1 sync_whatsapp_templates,
--      C2 apply_whatsapp_template_event, C3 record_whatsapp_inbound,
--      C4 render_whatsapp_message.
--   4. App RPCs: preview_whatsapp_message, queue_whatsapp_campaign,
--      cancel_whatsapp_campaign, request_whatsapp_template_sync.
--   5. ingest_form_lead(): the first message comes from the form_lead_created
--      automation (legacy path kept). log_lead_activity(): honours the
--      transaction's `leadmate.actor`.
--   6. The system user is renamed "MedCortico Bot" (it now also authors
--      WhatsApp replies and opt-outs).
--   7. Row level security, grants, Realtime.
-- =============================================================================

begin;

-- -----------------------------------------------------------------------------
-- 1. Tables
-- -----------------------------------------------------------------------------

-- The values LeadMate can fill by itself. A template uses one by naming a
-- variable exactly the key, e.g. {{teammate_name_auto}}. The fill logic for each
-- key is in whatsapp_auto_value(); adding a field = a row here + a branch there.
create table if not exists public.whatsapp_auto_fields (
  key         text primary key check (key ~ '^[a-z0-9_]+_auto$'),
  label       text not null,
  description text not null,
  sort        integer not null
);

insert into public.whatsapp_auto_fields (key, label, description, sort) values
  ('first_name_auto',          'Lead''s first name',     'First name of the form''s contact person, else of the lead name, without Dr/Mr/Mrs/Ms. If empty: "Doctor".', 10),
  ('lead_name_auto',           'Lead''s name',           'The lead''s name. If empty: "Doctor".', 20),
  ('contact_name_auto',        'Contact person''s name', 'The form''s contact person, else the lead name. If empty: "Doctor".', 30),
  ('practice_name_auto',       'Practice name',          'The form''s practice name, else the lead name. If empty: "your clinic".', 40),
  ('specialty_auto',           'Specialty',              'The lead''s specialty. If empty, the message is not sent to that lead.', 50),
  ('location_auto',            'City / location',        'The lead''s city or location. If empty, the message is not sent to that lead.', 60),
  ('interest_auto',            'Interested in',          'What the lead is interested in. If empty: "Online OPD".', 70),
  ('teammate_name_auto',       'Teammate''s name',       'Full name of the teammate the lead is assigned to. If empty: the organization name.', 80),
  ('teammate_first_name_auto', 'Teammate''s first name', 'First name of the teammate the lead is assigned to. If empty: the organization name.', 90),
  ('sender_name_auto',         'Sender''s name',         'For a campaign: whoever scheduled it. Otherwise the assigned teammate. If empty: the organization name.', 100),
  ('org_name_auto',            'Organization name',      'The organization''s name.', 110)
on conflict (key) do update set label = excluded.label, description = excluded.description, sort = excluded.sort;

-- Synced copy of the WhatsApp (Meta) templates, plus LeadMate's own settings.
create table if not exists public.whatsapp_templates (
  id                    uuid primary key default gen_random_uuid(),
  organization_id       uuid not null references public.organizations(id) on delete cascade,
  -- from WhatsApp (written only by sync_whatsapp_templates / apply_whatsapp_template_event)
  provider_template_id  text not null,
  name                  text not null,
  language              text not null,
  category              text,
  status                text not null,
  status_reason         text,
  flagged_disable_date  text,
  parameter_format      text not null check (parameter_format in ('named','positional','none')),
  components            jsonb not null,
  slots                 jsonb not null default '[]'::jsonb,
  supported             boolean not null default true,
  unsupported_reason    text,
  removed_at            timestamptz,
  synced_at             timestamptz not null default now(),
  -- LeadMate's settings (admins)
  variable_settings     jsonb not null default '{}'::jsonb,  -- manual slot key → {"default": text|null}
  hidden                boolean not null default false,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now(),
  unique (organization_id, name, language)
);
create index if not exists idx_wa_templates_org on public.whatsapp_templates (organization_id, name);

-- Rules: trigger → template + values. Only form_lead_created exists for now.
create table if not exists public.whatsapp_automations (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations(id) on delete cascade,
  trigger          text not null check (trigger in ('form_lead_created')),
  conditions       jsonb not null default '{}'::jsonb check (conditions = '{}'::jsonb),
  template_id      uuid references public.whatsapp_templates(id),
  variable_values  jsonb not null default '{}'::jsonb,
  delay_minutes    integer not null default 0 check (delay_minutes between 0 and 43200),
  enabled          boolean not null default true,
  created_by       uuid references public.users(id),
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);
-- v1: one rule per trigger. Drop this index when several rules per trigger are introduced.
create unique index if not exists whatsapp_automations_one_per_trigger_v1
  on public.whatsapp_automations (organization_id, trigger);

create table if not exists public.whatsapp_campaigns (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations(id) on delete cascade,
  name             text not null check (length(btrim(name)) between 1 and 120),
  template_id      uuid not null references public.whatsapp_templates(id),
  variable_values  jsonb not null,
  audience         jsonb not null,
  send_mode        text not null check (send_mode in ('at_time','next_window')),
  send_at          timestamptz not null,
  skipped          jsonb not null default '{}'::jsonb,
  created_by       uuid not null references public.users(id),
  created_at       timestamptz not null default now(),
  cancelled_at     timestamptz,
  cancelled_by     uuid references public.users(id)
);
create index if not exists idx_wa_campaigns_org on public.whatsapp_campaigns (organization_id, created_at desc);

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
create index if not exists idx_wa_sync_requests_org on public.whatsapp_sync_requests (organization_id, requested_at desc);

alter table public.whatsapp_messages
  add column if not exists template_id     uuid references public.whatsapp_templates(id),
  add column if not exists automation_id   uuid references public.whatsapp_automations(id) on delete set null,
  add column if not exists campaign_id     uuid references public.whatsapp_campaigns(id) on delete set null,
  add column if not exists variable_values jsonb,
  add column if not exists rendered        jsonb,
  add column if not exists replied_at      timestamptz;
create index if not exists idx_wa_messages_campaign on public.whatsapp_messages (campaign_id) where campaign_id is not null;
create unique index if not exists whatsapp_messages_campaign_lead
  on public.whatsapp_messages (campaign_id, lead_id) where campaign_id is not null;

-- An inbound WhatsApp message is processed once (C3 idempotency).
create unique index if not exists whatsapp_webhook_events_inbound_once
  on public.whatsapp_webhook_events (whatsapp_message_id) where event_type = 'message';

-- Reply tasks.
alter table public.tasks drop constraint if exists tasks_type_check;
alter table public.tasks add constraint tasks_type_check check (type in
  ('call','text','reply_check','general','deliver_demo','ai_review','dm','text_feedback','whatsapp_reply')) not valid;

drop trigger if exists update_whatsapp_templates_updated_at on public.whatsapp_templates;
create trigger update_whatsapp_templates_updated_at
  before update on public.whatsapp_templates
  for each row execute function public.update_updated_at_column();
drop trigger if exists update_whatsapp_automations_updated_at on public.whatsapp_automations;
create trigger update_whatsapp_automations_updated_at
  before update on public.whatsapp_automations
  for each row execute function public.update_updated_at_column();

-- The system user now also authors WhatsApp replies and opt-outs.
update public.users set full_name = 'MedCortico Bot'
 where is_system and full_name = 'Website form';

-- Every organization with form intake gets its (empty) first-message rule.
-- Organizations set up later get it from supabase/sql/tools/setup_form_intake.sql.
insert into public.whatsapp_automations (organization_id, trigger, template_id, enabled)
select s.organization_id, 'form_lead_created', null, s.initial_message_enabled
from public.intake_settings s
on conflict (organization_id, trigger) do nothing;

-- -----------------------------------------------------------------------------
-- 2. Internal helpers (no client may call these)
-- -----------------------------------------------------------------------------

-- What WhatsApp receives for a text value: whitespace runs collapsed, trimmed.
-- NULL when nothing is left.
create or replace function public.whatsapp_clean(p_value text)
returns text
language sql immutable
set search_path = public, pg_temp
as $$
  select nullif(btrim(regexp_replace(coalesce(p_value, ''), '\s+', ' ', 'g')), '')
$$;

create or replace function public.whatsapp_jarr(p jsonb)
returns jsonb
language sql immutable
set search_path = public, pg_temp
as $$
  select case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end
$$;

-- {{placeholders}} of a text, in order of first appearance, without repeats.
create or replace function public.whatsapp_placeholders(p_text text)
returns table (param text, n integer)
language sql immutable
set search_path = public, pg_temp
as $$
  select m.param, (row_number() over (order by min(m.ord)))::integer
  from (select r.x[1] as param, r.ord
          from regexp_matches(coalesce(p_text, ''), '\{\{\s*([A-Za-z0-9_]+)\s*\}\}', 'g')
               with ordinality as r(x, ord)) m
  group by m.param
  order by min(m.ord)
$$;

-- How a slot is named to people: {{price}}, Header {{x}}, Header image, Button 2 link ending…
create or replace function public.whatsapp_slot_label(p_slot jsonb)
returns text
language sql immutable
set search_path = public, pg_temp
as $$
  select case
    when p_slot->>'kind' = 'url_suffix'  then 'Button ' || ((p_slot->>'index')::integer + 1) || ' link ending'
    when p_slot->>'kind' = 'coupon_code' then 'Button ' || ((p_slot->>'index')::integer + 1) || ' coupon code'
    when p_slot->>'kind' in ('image','video','document') then 'Header ' || (p_slot->>'kind')
    when p_slot->>'component' = 'header' then 'Header {{' || (p_slot->>'param') || '}}'
    else '{{' || (p_slot->>'param') || '}}'
  end
$$;

create or replace function public.whatsapp_is_media(p_slot jsonb)
returns boolean
language sql immutable
set search_path = public, pg_temp
as $$
  select coalesce(p_slot->>'kind' in ('image','video','document'), false)
$$;

create or replace function public.whatsapp_template_sendable(p_template public.whatsapp_templates)
returns boolean
language sql stable
set search_path = public, pg_temp
as $$
  select p_template.status = 'APPROVED' and p_template.supported
     and p_template.removed_at is null and not p_template.hidden
$$;

-- Slots of one template as WhatsApp returns it (docs §4.3). The `_auto` rule:
-- a slot is filled automatically if and only if it is a header/body text
-- variable whose name ends in _auto. Nothing else decides it.
-- Returns {"slots": [...], "supported": bool, "unsupported_reason": text, "parameter_format": text}.
create or replace function public.whatsapp_template_slots(p_template jsonb)
returns jsonb
language plpgsql stable
set search_path = public, pg_temp
as $$
declare
  v_reason  text;
  v_header  jsonb := '[]'::jsonb;
  v_body    jsonb := '[]'::jsonb;
  v_buttons jsonb := '[]'::jsonb;
  v_params  text[] := '{}';
  v_comp    jsonb;
  v_type    text;
  v_fmt     text;
  v_param   text;
  v_n       integer;
  v_ex      text;
  v_slot    jsonb;
  v_btn     jsonb;
  v_i       bigint;
  v_btype   text;
  v_pf      text;
  v_named   text;
begin
  if upper(coalesce(p_template->>'category', '')) = 'AUTHENTICATION' then
    v_reason := 'Authentication templates are not supported';
  end if;

  for v_comp in select value from jsonb_array_elements(public.whatsapp_jarr(p_template->'components')) loop
    v_type := upper(coalesce(v_comp->>'type', ''));

    if v_type in ('HEADER', 'BODY') then
      v_fmt := upper(coalesce(v_comp->>'format', 'TEXT'));
      if v_type = 'HEADER' and v_fmt in ('IMAGE', 'VIDEO', 'DOCUMENT') then
        v_header := v_header || jsonb_build_array(jsonb_build_object(
          'key', 'header.media', 'component', 'header', 'kind', lower(v_fmt), 'fill', 'manual'));
        continue;
      elsif v_type = 'HEADER' and v_fmt = 'LOCATION' then
        v_reason := coalesce(v_reason, 'Location headers are not supported');
        continue;
      elsif v_fmt <> 'TEXT' then
        v_reason := coalesce(v_reason, initcap(v_fmt) || ' headers are not supported');
        continue;
      end if;

      v_named := case v_type when 'HEADER' then 'header_text_named_params' else 'body_text_named_params' end;
      for v_param, v_n in select p.param, p.n from public.whatsapp_placeholders(v_comp->>'text') p loop
        v_params := v_params || v_param;
        v_ex := (select e->>'example' from jsonb_array_elements(public.whatsapp_jarr(v_comp#>array['example', v_named])) e
                  where e->>'param_name' = v_param limit 1);
        if v_ex is null then
          v_ex := case
            when v_type = 'HEADER' then v_comp#>>array['example', 'header_text', (v_n - 1)::text]
            when v_param ~ '^\d+$' then v_comp#>>array['example', 'body_text', '0', ((v_param::integer) - 1)::text]
            else v_comp#>>array['example', 'body_text', '0', (v_n - 1)::text]
          end;
        end if;
        v_slot := jsonb_build_object(
          'key', case when v_type = 'HEADER' then 'header.' || v_param else v_param end,
          'component', lower(v_type), 'kind', 'text', 'param', v_param);
        if v_param ~ '_auto$' then
          v_slot := v_slot || jsonb_build_object('fill', 'auto', 'auto_field', v_param);
          if not exists (select 1 from public.whatsapp_auto_fields f where f.key = v_param) then
            v_reason := coalesce(v_reason, '{{' || v_param || '}} is not a value LeadMate can fill');
          end if;
        else
          v_slot := v_slot || jsonb_build_object('fill', 'manual');
        end if;
        if v_ex is not null then
          v_slot := v_slot || jsonb_build_object('example', v_ex);
        end if;
        if v_type = 'HEADER' then
          v_header := v_header || jsonb_build_array(v_slot);
        else
          v_body := v_body || jsonb_build_array(v_slot);
        end if;
      end loop;

    elsif v_type = 'BUTTONS' then
      for v_btn, v_i in select b.value, b.ord - 1 from jsonb_array_elements(public.whatsapp_jarr(v_comp->'buttons'))
                                                       with ordinality as b(value, ord) loop
        v_btype := upper(coalesce(v_btn->>'type', ''));
        v_ex := case when jsonb_typeof(v_btn->'example') = 'array' then v_btn->'example'->>0
                     else v_btn->>'example' end;
        if v_btype = 'URL' then
          if coalesce(v_btn->>'url', '') like '%{{%' then
            v_slot := jsonb_build_object('key', 'button.' || v_i, 'component', 'button', 'kind', 'url_suffix',
                                         'index', v_i, 'fill', 'manual');
            v_buttons := v_buttons || jsonb_build_array(v_slot || case when v_ex is not null then jsonb_build_object('example', v_ex) else '{}'::jsonb end);
          end if;
        elsif v_btype = 'COPY_CODE' then
          v_slot := jsonb_build_object('key', 'button.' || v_i, 'component', 'button', 'kind', 'coupon_code',
                                       'index', v_i, 'fill', 'manual');
          v_buttons := v_buttons || jsonb_build_array(v_slot || case when v_ex is not null then jsonb_build_object('example', v_ex) else '{}'::jsonb end);
        elsif v_btype not in ('QUICK_REPLY', 'PHONE_NUMBER') then
          v_reason := coalesce(v_reason, coalesce(nullif(v_btype, ''), 'Unknown') || ' buttons are not supported');
        end if;
      end loop;

    elsif v_type <> 'FOOTER' then
      v_reason := coalesce(v_reason, coalesce(nullif(v_type, ''), 'Unknown component') || ' is not supported');
    end if;
  end loop;

  v_pf := lower(coalesce(p_template->>'parameter_format', ''));
  if v_pf not in ('named', 'positional') then
    v_pf := case
      when cardinality(v_params) = 0 then 'none'
      when (select bool_and(x ~ '^\d+$') from unnest(v_params) x) then 'positional'
      else 'named' end;
  end if;

  return jsonb_build_object(
    'slots', v_header || v_body || v_buttons,
    'supported', v_reason is null,
    'unsupported_reason', v_reason,
    'parameter_format', v_pf);
end
$$;

-- Keeps admin defaults across syncs: one {"default": …} entry per manual slot.
-- Entries of slots that are gone or no longer manual are dropped; a default
-- that is no longer valid for its slot is cleared (a sync must never fail on it).
create or replace function public.whatsapp_reconcile_settings(p_slots jsonb, p_settings jsonb)
returns jsonb
language plpgsql immutable
set search_path = public, pg_temp
as $$
declare
  v_out  jsonb := '{}'::jsonb;
  v_slot jsonb;
  v_def  text;
begin
  for v_slot in select value from jsonb_array_elements(public.whatsapp_jarr(p_slots)) loop
    continue when v_slot->>'fill' <> 'manual';
    v_def := case when jsonb_typeof(p_settings #> array[v_slot->>'key', 'default']) = 'string'
                  then nullif(btrim(p_settings #>> array[v_slot->>'key', 'default']), '') end;
    if v_def ~* '_auto$' or (public.whatsapp_is_media(v_slot) and v_def !~* '^https://') then
      v_def := null;
    end if;
    v_out := v_out || jsonb_build_object(v_slot->>'key', jsonb_build_object('default', v_def));
  end loop;
  return v_out;
end
$$;

-- Admin defaults (docs §4.4). Normalizes, or raises 22023 with a readable message.
create or replace function public.whatsapp_templates_check_settings()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_key   text;
  v_slot  jsonb;
  v_entry jsonb;
  v_def   text;
  v_out   jsonb := '{}'::jsonb;
begin
  new.variable_settings := coalesce(new.variable_settings, '{}'::jsonb);
  if jsonb_typeof(new.variable_settings) <> 'object' then
    raise exception 'Variable settings must be an object' using errcode = '22023';
  end if;
  for v_key in select jsonb_object_keys(new.variable_settings) loop
    select s.value into v_slot from jsonb_array_elements(new.slots) s where s.value->>'key' = v_key;
    if v_slot is null then
      raise exception '"%" is not a variable of %', v_key, new.name using errcode = '22023';
    elsif v_slot->>'fill' = 'auto' then
      raise exception '% is filled automatically and has no default', public.whatsapp_slot_label(v_slot)
        using errcode = '22023';
    end if;
  end loop;
  for v_slot in select value from jsonb_array_elements(new.slots) loop
    continue when v_slot->>'fill' <> 'manual';
    v_entry := new.variable_settings->(v_slot->>'key');
    if v_entry is not null and (jsonb_typeof(v_entry) <> 'object'
        or jsonb_typeof(coalesce(v_entry->'default', 'null'::jsonb)) not in ('string', 'null')) then
      raise exception 'The default for % must be text', public.whatsapp_slot_label(v_slot) using errcode = '22023';
    end if;
    v_def := nullif(btrim(v_entry->>'default'), '');
    if v_def ~* '_auto$' then
      raise exception 'Values can''t end in _auto. Whether a variable is filled automatically depends only on its name in the approved template.'
        using errcode = '22023';
    end if;
    if public.whatsapp_is_media(v_slot) and v_def !~* '^https://' then
      raise exception 'The default for % must be a link starting with https://', public.whatsapp_slot_label(v_slot)
        using errcode = '22023';
    end if;
    v_out := v_out || jsonb_build_object(v_slot->>'key', jsonb_build_object('default', v_def));
  end loop;
  new.variable_settings := v_out;
  return new;
end
$$;
drop trigger if exists whatsapp_templates_check_settings on public.whatsapp_templates;
create trigger whatsapp_templates_check_settings
  before insert or update of variable_settings on public.whatsapp_templates
  for each row execute function public.whatsapp_templates_check_settings();

-- The values typed for one send (automation or campaign), completed with the
-- template's defaults (docs §4.6). Returns every manual key, or raises 22023.
create or replace function public.validate_whatsapp_values(p_template public.whatsapp_templates, p_values jsonb)
returns jsonb
language plpgsql stable
set search_path = public, pg_temp
as $$
declare
  v_values jsonb := coalesce(p_values, '{}'::jsonb);
  v_out    jsonb := '{}'::jsonb;
  v_key    text;
  v_slot   jsonb;
  v_val    text;
begin
  if jsonb_typeof(v_values) <> 'object' then
    raise exception 'Values must be an object' using errcode = '22023';
  end if;
  for v_key in select jsonb_object_keys(v_values) loop
    select s.value into v_slot from jsonb_array_elements(p_template.slots) s where s.value->>'key' = v_key;
    if v_slot is null then
      raise exception '"%" is not a variable of %', v_key, p_template.name using errcode = '22023';
    elsif v_slot->>'fill' = 'auto' then
      raise exception '% is filled automatically', public.whatsapp_slot_label(v_slot) using errcode = '22023';
    end if;
  end loop;
  for v_slot in select value from jsonb_array_elements(p_template.slots) loop
    continue when v_slot->>'fill' <> 'manual';
    v_val := nullif(btrim(case when jsonb_typeof(v_values->(v_slot->>'key')) in ('string', 'number')
                               then v_values->>(v_slot->>'key') end), '');
    v_val := coalesce(v_val, nullif(btrim(p_template.variable_settings #>> array[v_slot->>'key', 'default']), ''));
    if v_val is null or (not public.whatsapp_is_media(v_slot) and v_slot->>'kind' <> 'coupon_code'
                         and public.whatsapp_clean(v_val) is null) then
      raise exception 'Enter a value for %', public.whatsapp_slot_label(v_slot) using errcode = '22023';
    end if;
    if v_val ~* '_auto$' then
      raise exception 'Values can''t end in _auto. Whether a variable is filled automatically depends only on its name in the approved template.'
        using errcode = '22023';
    end if;
    if public.whatsapp_is_media(v_slot) and v_val !~* '^https://' then
      raise exception '% must be a link starting with https://', public.whatsapp_slot_label(v_slot) using errcode = '22023';
    end if;
    v_out := v_out || jsonb_build_object(v_slot->>'key', v_val);
  end loop;
  return v_out;
end
$$;

-- The value of one auto field for one lead (docs §4.1), with its fallback.
-- NULL = no value ("fails": the message is not sent to that lead).
create or replace function public.whatsapp_auto_value(p_key text, p_lead public.leads, p_campaign_creator uuid)
returns text
language plpgsql stable
set search_path = public, pg_temp
as $$
declare
  v_name     text := case when btrim(coalesce(p_lead.name, '')) in ('', 'Unnamed lead', 'Unnamed') then null
                          else public.whatsapp_clean(p_lead.name) end;
  v_contact  text := coalesce(public.whatsapp_clean(p_lead.form_data->>'contact_name'), v_name);
  v_org      text;
  v_teammate text;
  v_sender   text;
begin
  select name into v_org from public.organizations where id = p_lead.organization_id;
  select public.whatsapp_clean(full_name) into v_teammate from public.users where id = p_lead.assigned_to;
  return case p_key
    when 'first_name_auto'    then coalesce(nullif(split_part(
                                     regexp_replace(coalesce(v_contact, ''), '^(dr|mr|mrs|ms)\.?\s+', '', 'i'), ' ', 1), ''),
                                   'Doctor')
    when 'lead_name_auto'     then coalesce(v_name, 'Doctor')
    when 'contact_name_auto'  then coalesce(v_contact, 'Doctor')
    when 'practice_name_auto' then coalesce(public.whatsapp_clean(p_lead.form_data->>'practice_name'), v_name, 'your clinic')
    when 'specialty_auto'     then public.whatsapp_clean(p_lead.specialty)
    when 'location_auto'      then public.whatsapp_clean(p_lead.location)
    when 'interest_auto'      then coalesce(public.whatsapp_clean(p_lead.interest), 'Online OPD')
    when 'teammate_name_auto' then coalesce(v_teammate, v_org)
    when 'teammate_first_name_auto' then coalesce(nullif(split_part(coalesce(v_teammate, ''), ' ', 1), ''), v_org)
    when 'sender_name_auto'   then coalesce(
                                     case when p_campaign_creator is not null then
                                       (select public.whatsapp_clean(full_name) from public.users where id = p_campaign_creator)
                                     else v_teammate end,
                                     v_org)
    when 'org_name_auto'      then v_org
  end;
end
$$;

-- The single fill function (docs §4.6), used by C4 and the previews.
-- Returns {"ok":true,"template":{…},"values":{…},"preview_text":"…"} or {"ok":false,"errors":[…]}.
create or replace function public.build_whatsapp_template(
  p_template public.whatsapp_templates,
  p_values jsonb,
  p_lead public.leads,
  p_campaign_creator uuid,
  p_collect_all boolean
)
returns jsonb
language plpgsql stable
set search_path = public, pg_temp
as $$
declare
  v_named      boolean := p_template.parameter_format = 'named';
  v_values     jsonb := '{}'::jsonb;
  v_errors     jsonb := '[]'::jsonb;
  v_slot       jsonb;
  v_val        text;
  v_header     jsonb := '[]'::jsonb;
  v_body       jsonb := '[]'::jsonb;
  v_components jsonb := '[]'::jsonb;
  v_param      jsonb;
  v_comp       jsonb;
  v_text       text;
  v_parts      text[] := '{}';
begin
  for v_slot in select value from jsonb_array_elements(p_template.slots) loop
    if v_slot->>'fill' = 'auto' then
      v_val := public.whatsapp_clean(public.whatsapp_auto_value(v_slot->>'auto_field', p_lead, p_campaign_creator));
      if v_val is null then
        v_errors := v_errors || to_jsonb(format('No value for {{%s}} (%s) for this lead', v_slot->>'param',
          coalesce((select label from public.whatsapp_auto_fields where key = v_slot->>'auto_field'), v_slot->>'auto_field')));
      end if;
    else
      v_val := coalesce(
        case when jsonb_typeof(p_values->(v_slot->>'key')) in ('string', 'number') then p_values->>(v_slot->>'key') end,
        p_template.variable_settings #>> array[v_slot->>'key', 'default']);
      v_val := case when public.whatsapp_is_media(v_slot) or v_slot->>'kind' = 'coupon_code'
                    then nullif(btrim(v_val), '') else public.whatsapp_clean(v_val) end;
      if v_val is null then
        v_errors := v_errors || to_jsonb('Enter a value for ' || public.whatsapp_slot_label(v_slot));
      end if;
    end if;
    if v_val is null then
      if not p_collect_all then
        return jsonb_build_object('ok', false, 'errors', v_errors);
      end if;
      continue;
    end if;
    v_values := v_values || jsonb_build_object(v_slot->>'key', v_val);

    if public.whatsapp_is_media(v_slot) then
      v_header := v_header || jsonb_build_array(jsonb_build_object('type', v_slot->>'kind',
                                v_slot->>'kind', jsonb_build_object('link', v_val)));
    elsif v_slot->>'kind' = 'text' then
      v_param := jsonb_build_object('type', 'text', 'text', v_val);
      if v_named then
        v_param := v_param || jsonb_build_object('parameter_name', v_slot->>'param');
      end if;
      if v_slot->>'component' = 'header' then
        v_header := v_header || jsonb_build_array(v_param);
      else
        v_body := v_body || jsonb_build_array(v_param || jsonb_build_object('_n', v_slot->>'param'));
      end if;
    end if;
  end loop;

  if jsonb_array_length(v_errors) > 0 then
    return jsonb_build_object('ok', false, 'errors', v_errors);
  end if;

  -- Positional body parameters go in number order; named ones in slot order.
  if not v_named then
    select coalesce(jsonb_agg(p order by (p->>'_n')::integer), '[]'::jsonb) into v_body
      from jsonb_array_elements(v_body) p;
  end if;
  select coalesce(jsonb_agg(p - '_n'), '[]'::jsonb) into v_body from jsonb_array_elements(v_body) p;

  if jsonb_array_length(v_header) > 0 then
    v_components := v_components || jsonb_build_array(jsonb_build_object('type', 'header', 'parameters', v_header));
  end if;
  if jsonb_array_length(v_body) > 0 then
    v_components := v_components || jsonb_build_array(jsonb_build_object('type', 'body', 'parameters', v_body));
  end if;
  for v_slot in select value from jsonb_array_elements(p_template.slots) where value->>'component' = 'button'
                order by (value->>'index')::integer loop
    v_components := v_components || jsonb_build_array(jsonb_build_object(
      'type', 'button',
      'sub_type', case v_slot->>'kind' when 'url_suffix' then 'url' else 'copy_code' end,
      'index', v_slot->>'index',
      'parameters', jsonb_build_array(case v_slot->>'kind'
        when 'url_suffix' then jsonb_build_object('type', 'text', 'text', v_values->>(v_slot->>'key'))
        else jsonb_build_object('type', 'coupon_code', 'coupon_code', v_values->>(v_slot->>'key')) end)));
  end loop;

  -- Preview: header text, body, footer, with the values filled in.
  for v_comp in select value from jsonb_array_elements(p_template.components) loop
    continue when upper(coalesce(v_comp->>'type', '')) not in ('HEADER', 'BODY', 'FOOTER')
               or upper(coalesce(v_comp->>'format', 'TEXT')) <> 'TEXT'
               or nullif(v_comp->>'text', '') is null;
    v_text := v_comp->>'text';
    for v_slot in select value from jsonb_array_elements(p_template.slots)
                  where value->>'kind' = 'text'
                    and value->>'component' = lower(v_comp->>'type') loop
      v_text := regexp_replace(v_text, '\{\{\s*' || (v_slot->>'param') || '\s*\}\}',
                               replace(v_values->>(v_slot->>'key'), '\', '\\'), 'g');
    end loop;
    v_parts := v_parts || v_text;
  end loop;

  return jsonb_build_object(
    'ok', true,
    'template', jsonb_build_object(
      'name', p_template.name,
      'language', jsonb_build_object('code', p_template.language),
      'components', v_components),
    'values', v_values,
    'preview_text', array_to_string(v_parts, E'\n\n'));
end
$$;

-- Automations (docs §4.5): checked when the template or the values change.
create or replace function public.whatsapp_automations_check()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare v_tpl public.whatsapp_templates;
begin
  if tg_op = 'INSERT' then
    new.created_by := coalesce(new.created_by, auth.uid());
  end if;
  new.variable_values := coalesce(new.variable_values, '{}'::jsonb);
  if new.template_id is null then
    if tg_op = 'INSERT' or new.template_id is distinct from old.template_id then
      new.variable_values := '{}'::jsonb;
    end if;
    return new;
  end if;
  if tg_op = 'UPDATE' and new.template_id is not distinct from old.template_id
     and new.variable_values is not distinct from old.variable_values then
    return new;  -- e.g. switched on/off: don't re-check a template that has since been paused
  end if;
  select * into v_tpl from public.whatsapp_templates where id = new.template_id;
  if not found or v_tpl.organization_id <> new.organization_id or not public.whatsapp_template_sendable(v_tpl) then
    raise exception 'Pick an approved template' using errcode = '22023';
  end if;
  new.variable_values := public.validate_whatsapp_values(v_tpl, new.variable_values);
  return new;
end
$$;
drop trigger if exists whatsapp_automations_check on public.whatsapp_automations;
create trigger whatsapp_automations_check
  before insert or update on public.whatsapp_automations
  for each row execute function public.whatsapp_automations_check();

-- Who caused a change made by a function rather than a signed-in person
-- (set with set_config('leadmate.actor', <user id>, true)). NULL if unset or not a uuid.
create or replace function public.leadmate_actor()
returns uuid
language plpgsql stable
set search_path = public, pg_temp
as $$
declare v text := nullif(current_setting('leadmate.actor', true), '');
begin
  if v ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return v::uuid;
  end if;
  return null;
end
$$;

-- -----------------------------------------------------------------------------
-- 3. Backend RPCs (service_role only). Contract: docs §3.3.
-- -----------------------------------------------------------------------------

-- C1. Replace the catalog with the complete list PinBot returned.
-- p_templates: every element of `data`, all pages, unmodified.
create or replace function public.sync_whatsapp_templates(p_organization_id uuid, p_templates jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_t        jsonb;
  v_d        jsonb;
  v_id       uuid;
  v_inserted boolean;
  v_seen     uuid[] := '{}';
  v_added    integer := 0;
  v_updated  integer := 0;
  v_removed  integer := 0;
  v_unsup    integer := 0;
  v_reason   text;
begin
  if jsonb_typeof(p_templates) is distinct from 'array' then
    raise exception 'p_templates must be a JSON array' using errcode = '22023';
  end if;
  if not exists (select 1 from public.organizations where id = p_organization_id) then
    raise exception 'Unknown organization %', p_organization_id using errcode = '22023';
  end if;

  for v_t in select value from jsonb_array_elements(p_templates) loop
    continue when jsonb_typeof(v_t) <> 'object'
               or nullif(v_t->>'name', '') is null or nullif(v_t->>'language', '') is null;
    v_d := public.whatsapp_template_slots(v_t);
    v_reason := nullif(nullif(btrim(v_t->>'rejected_reason'), ''), 'NONE');
    insert into public.whatsapp_templates as w
      (organization_id, provider_template_id, name, language, category, status, status_reason,
       parameter_format, components, slots, supported, unsupported_reason, removed_at, synced_at, variable_settings)
    values
      (p_organization_id, coalesce(v_t->>'id', ''), v_t->>'name', v_t->>'language', v_t->>'category',
       upper(coalesce(v_t->>'status', 'UNKNOWN')), v_reason,
       v_d->>'parameter_format', public.whatsapp_jarr(v_t->'components'), v_d->'slots',
       (v_d->>'supported')::boolean, v_d->>'unsupported_reason', null, now(),
       public.whatsapp_reconcile_settings(v_d->'slots', '{}'::jsonb))
    on conflict (organization_id, name, language) do update set
      provider_template_id = excluded.provider_template_id,
      category             = excluded.category,
      status               = excluded.status,
      status_reason        = excluded.status_reason,
      flagged_disable_date = case when excluded.status = 'APPROVED' then w.flagged_disable_date end,
      parameter_format     = excluded.parameter_format,
      components           = excluded.components,
      slots                = excluded.slots,
      supported            = excluded.supported,
      unsupported_reason   = excluded.unsupported_reason,
      removed_at           = null,
      synced_at            = now(),
      variable_settings    = public.whatsapp_reconcile_settings(excluded.slots, w.variable_settings)
    returning w.id, (w.xmax = 0) into v_id, v_inserted;

    v_seen := v_seen || v_id;
    if v_inserted then v_added := v_added + 1; else v_updated := v_updated + 1; end if;
    if not (v_d->>'supported')::boolean then v_unsup := v_unsup + 1; end if;
  end loop;

  update public.whatsapp_templates set removed_at = now()
   where organization_id = p_organization_id and removed_at is null and not (id = any (v_seen));
  get diagnostics v_removed = row_count;

  return jsonb_build_object('added', v_added, 'updated', v_updated, 'removed', v_removed, 'unsupported', v_unsup);
end
$$;

-- C2. A template status or category callback.
create or replace function public.apply_whatsapp_template_event(p_organization_id uuid, p_field text, p_value jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_tpl   public.whatsapp_templates;
  v_event text := upper(coalesce(p_value->>'event', ''));
begin
  if p_field not in ('message_template_status_update', 'template_category_update') then
    raise exception 'Unknown template event field %', p_field using errcode = '22023';
  end if;

  select * into v_tpl from public.whatsapp_templates
   where organization_id = p_organization_id
     and provider_template_id = nullif(p_value->>'message_template_id', '');
  if not found then
    select * into v_tpl from public.whatsapp_templates
     where organization_id = p_organization_id
       and name = p_value->>'message_template_name'
       and language = p_value->>'message_template_language';
  end if;

  if v_tpl.id is not null then
    if p_field = 'template_category_update' then
      update public.whatsapp_templates set category = coalesce(p_value->>'new_category', category) where id = v_tpl.id;
    elsif v_event in ('APPROVED', 'REINSTATED') then
      update public.whatsapp_templates set status = 'APPROVED', status_reason = null, flagged_disable_date = null
       where id = v_tpl.id;
    elsif v_event = 'REJECTED' then
      update public.whatsapp_templates set status = 'REJECTED',
             status_reason = nullif(nullif(btrim(p_value->>'reason'), ''), 'NONE') where id = v_tpl.id;
    elsif v_event = 'PAUSED' then
      update public.whatsapp_templates set status = 'PAUSED', status_reason = p_value#>>'{other_info,description}'
       where id = v_tpl.id;
    elsif v_event = 'FLAGGED' then
      update public.whatsapp_templates set flagged_disable_date = p_value#>>'{disable_info,disable_date}'
       where id = v_tpl.id;
    elsif v_event <> '' then
      update public.whatsapp_templates set status = v_event where id = v_tpl.id;
    end if;
  end if;

  insert into public.whatsapp_webhook_events (organization_id, event_type, payload, processed, processed_at)
  values (p_organization_id, 'template_update', coalesce(p_value, '{}'::jsonb), true, now());

  insert into public.whatsapp_sync_requests (organization_id, reason)
  values (p_organization_id, 'template_event')
  on conflict (organization_id) where completed_at is null do nothing;

  return jsonb_build_object('matched', v_tpl.id is not null, 'sync_requested', true);
end
$$;

-- C3. One inbound WhatsApp message (normalized by the backend, docs §3.3).
-- Unknown numbers are dropped without storing anything (patients share the number).
create or replace function public.record_whatsapp_inbound(p_organization_id uuid, p_message jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_wamid   text := nullif(btrim(p_message->>'wamid'), '');
  v_from    text := nullif(regexp_replace(coalesce(p_message->>'from', ''), '\D', '', 'g'), '');
  v_text    text := p_message->>'text';
  v_at      timestamptz;
  v_lead    public.leads;
  v_event   uuid;
  v_msg_id  uuid;
  v_author  uuid;
  v_tz      text;
  v_today   date;
  v_word    text;
  v_summary text;
  v_task    uuid;
begin
  if v_wamid is null or v_from is null then
    raise exception 'wamid and from are required' using errcode = '22023';
  end if;
  begin
    v_at := coalesce(nullif(p_message->>'timestamp', '')::timestamptz, now());
  exception when others then
    v_at := now();
  end;

  -- 1. The lead with this number (same rule as ingest_form_lead).
  select * into v_lead from public.leads l
   where l.organization_id = p_organization_id
     and (regexp_replace(coalesce(l.phone, l.contact, ''), '\D', '', 'g') = v_from
          or (length(v_from) >= 10 and length(regexp_replace(coalesce(l.phone, l.contact, ''), '\D', '', 'g')) >= 10
              and right(regexp_replace(coalesce(l.phone, l.contact, ''), '\D', '', 'g'), 10) = right(v_from, 10)))
   order by l.created_at
   limit 1;
  if not found then
    return jsonb_build_object('result', 'unmatched', 'lead_id', null);
  end if;

  -- 2. Once per wamid.
  insert into public.whatsapp_webhook_events (organization_id, event_type, whatsapp_message_id, recipient_phone,
                                              payload, processed, processed_at)
  values (p_organization_id, 'message', v_wamid, v_from, p_message, true, now())
  on conflict (whatsapp_message_id) where event_type = 'message' do nothing
  returning id into v_event;
  if v_event is null then
    return jsonb_build_object('result', 'duplicate', 'lead_id', v_lead.id);
  end if;

  -- 3. The message it answers.
  if nullif(p_message->>'context_wamid', '') is not null then
    select id into v_msg_id from public.whatsapp_messages
     where organization_id = p_organization_id and lead_id = v_lead.id
       and whatsapp_message_id = p_message->>'context_wamid'
     limit 1;
  end if;
  if v_msg_id is null then
    select id into v_msg_id from public.whatsapp_messages
     where organization_id = p_organization_id and lead_id = v_lead.id
       and status in ('sent', 'delivered', 'read') and sent_at >= now() - interval '7 days'
     order by sent_at desc
     limit 1;
  end if;
  if v_msg_id is not null then
    update public.whatsapp_messages set replied_at = v_at where id = v_msg_id and replied_at is null;
  end if;

  -- 4. Author of what follows, also for the triggers' activity log.
  select system_user_id into v_author from public.intake_settings where organization_id = p_organization_id;
  v_author := coalesce(v_author, v_lead.assigned_to);
  perform set_config('leadmate.actor', v_author::text, true);
  select timezone into v_tz from public.whatsapp_send_preferences where organization_id = p_organization_id;
  v_today := (now() at time zone coalesce(v_tz, 'Asia/Kolkata'))::date;

  -- 5. STOP.
  v_word := btrim(regexp_replace(upper(btrim(coalesce(v_text, p_message->>'button_payload', ''))), '[.!]+$', ''));
  if v_word in ('STOP', 'STOP ALL', 'UNSUBSCRIBE') then
    update public.leads set status = 'do-not-call' where id = v_lead.id and status <> 'do-not-call';
    update public.whatsapp_messages set status = 'cancelled' where lead_id = v_lead.id and status = 'scheduled';
    insert into public.interactions (lead_id, user_id, organization_id, kind, summary, data, interaction_date)
    values (v_lead.id, v_author, p_organization_id, 'whatsapp_opt_out',
            'Replied STOP on WhatsApp. Marked Do not call.',
            p_message || jsonb_build_object('message_id', v_msg_id), v_today);
    return jsonb_build_object('result', 'opt_out', 'lead_id', v_lead.id);
  end if;

  -- 6. A reply.
  v_summary := coalesce(left(nullif(btrim(v_text), ''), 500), '[' || coalesce(nullif(p_message->>'type', ''), 'message') || ']');
  insert into public.interactions (lead_id, user_id, organization_id, kind, summary, data, interaction_date)
  values (v_lead.id, v_author, p_organization_id, 'whatsapp_reply', v_summary,
          p_message || jsonb_build_object('message_id', v_msg_id), v_today);
  update public.tasks set is_done = true, closed_reason = 'replied', completed_at = now()
   where lead_id = v_lead.id and type = 'reply_check' and not is_done;
  update public.tasks set note = right(coalesce(note || E'\n', '') || v_summary, 2000), due_date = v_today
   where id = (select id from public.tasks where lead_id = v_lead.id and type = 'whatsapp_reply' and not is_done
               order by created_at limit 1)
  returning id into v_task;
  if v_task is null then
    insert into public.tasks (organization_id, user_id, lead_id, type, title, note, due_date)
    values (p_organization_id, v_lead.assigned_to, v_lead.id, 'whatsapp_reply',
            'WhatsApp reply from ' || v_lead.name, v_summary, v_today);
  end if;
  return jsonb_build_object('result', 'reply', 'lead_id', v_lead.id);
end
$$;

-- C4. Called by the sender after claiming a row with template_id: fills every
-- slot (auto ones from the lead as it is now) and returns the object to send.
create or replace function public.render_whatsapp_message(p_message_id uuid)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_msg     public.whatsapp_messages;
  v_tpl     public.whatsapp_templates;
  v_lead    public.leads;
  v_creator uuid;
  v_r       jsonb;
begin
  select * into v_msg from public.whatsapp_messages where id = p_message_id;
  if not found then
    return jsonb_build_object('ok', false, 'hold', false, 'error', 'Message not found');
  end if;
  if v_msg.template_id is null then
    return jsonb_build_object('ok', false, 'hold', false, 'error', 'Not a template message');
  end if;
  select * into v_tpl from public.whatsapp_templates where id = v_msg.template_id;
  if v_tpl.removed_at is not null then
    return jsonb_build_object('ok', false, 'hold', false, 'error', 'Template ' || v_tpl.name || ' was deleted in WhatsApp');
  elsif v_tpl.status = 'PAUSED' then
    return jsonb_build_object('ok', false, 'hold', true, 'error', 'Template ' || v_tpl.name || ' is paused by WhatsApp');
  elsif v_tpl.status <> 'APPROVED' then
    return jsonb_build_object('ok', false, 'hold', false, 'error', 'Template ' || v_tpl.name || ' is ' || v_tpl.status);
  elsif not v_tpl.supported then
    return jsonb_build_object('ok', false, 'hold', false, 'error', v_tpl.unsupported_reason);
  end if;
  select * into v_lead from public.leads where id = v_msg.lead_id;
  if v_msg.campaign_id is not null then
    select created_by into v_creator from public.whatsapp_campaigns where id = v_msg.campaign_id;
  end if;
  v_r := public.build_whatsapp_template(v_tpl, coalesce(v_msg.variable_values, '{}'::jsonb), v_lead, v_creator, false);
  if (v_r->>'ok')::boolean then
    return v_r || jsonb_build_object('hold', false);
  end if;
  return v_r || jsonb_build_object('hold', false, 'error', v_r->'errors'->>0);
end
$$;

-- -----------------------------------------------------------------------------
-- 4. App RPCs (signed-in members)
-- -----------------------------------------------------------------------------

-- Preview for one lead. Does not require the template to be sendable; missing
-- values come back as errors instead of raising.
create or replace function public.preview_whatsapp_message(p_template_id uuid, p_variable_values jsonb, p_lead_id uuid)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org  uuid := public.current_org_id();
  v_tpl  public.whatsapp_templates;
  v_lead public.leads;
begin
  select * into v_tpl from public.whatsapp_templates where id = p_template_id;
  select * into v_lead from public.leads where id = p_lead_id;
  if v_org is null or v_tpl.organization_id is distinct from v_org or v_lead.organization_id is distinct from v_org then
    raise exception 'Template or lead not found in your workspace' using errcode = '42501';
  end if;
  return public.build_whatsapp_template(v_tpl, coalesce(p_variable_values, '{}'::jsonb), v_lead, null, true);
end
$$;

-- Schedule (or, with dry_run, check) a campaign: one message per eligible lead.
create or replace function public.queue_whatsapp_campaign(p_campaign jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_uid      uuid := auth.uid();
  v_org      uuid := public.current_org_id();
  v_admin    boolean := public.is_org_admin();
  v_tpl      public.whatsapp_templates;
  v_values   jsonb;
  v_ids      uuid[];
  v_mode     text := coalesce(nullif(p_campaign->>'send_mode', ''), 'next_window');
  v_send_at  timestamptz;
  v_name     text := btrim(coalesce(p_campaign->>'name', ''));
  v_dry      boolean := coalesce((p_campaign->>'dry_run')::boolean, false);
  v_cc       text;
  v_lead     public.leads;
  v_phone    text;
  v_r        jsonb;
  v_eligible jsonb := '[]'::jsonb;   -- [{lead_id, phone}]
  v_previews jsonb := '[]'::jsonb;
  v_skip     jsonb := jsonb_build_object('no_phone', 0, 'do_not_call', 0, 'missing_value', 0);
  v_result   jsonb;
  v_cid      uuid;
  v_e        jsonb;
begin
  if v_uid is null or v_org is null then
    raise exception 'You are not a member of a workspace' using errcode = '42501';
  end if;
  select * into v_tpl from public.whatsapp_templates
   where id = nullif(p_campaign->>'template_id', '')::uuid and organization_id = v_org;
  if not found or not public.whatsapp_template_sendable(v_tpl) then
    raise exception 'Pick an approved template' using errcode = '22023';
  end if;
  v_values := public.validate_whatsapp_values(v_tpl, p_campaign->'variable_values');

  select coalesce(array_agg(distinct x::uuid), '{}') into v_ids
    from jsonb_array_elements_text(public.whatsapp_jarr(p_campaign->'lead_ids')) x;
  if cardinality(v_ids) = 0 then
    raise exception 'Choose at least one lead' using errcode = '22023';
  end if;
  if (select count(*) from public.leads where id = any (v_ids) and organization_id = v_org) <> cardinality(v_ids) then
    raise exception 'Some of these leads are not in your workspace' using errcode = '42501';
  end if;
  if not v_admin and exists (select 1 from public.leads where id = any (v_ids) and assigned_to <> v_uid) then
    raise exception 'You can only message leads assigned to you' using errcode = '42501';
  end if;
  if not v_dry and (length(v_name) < 1 or length(v_name) > 120) then
    raise exception 'Give the campaign a name (up to 120 characters)' using errcode = '22023';
  end if;

  if v_mode = 'next_window' then
    v_send_at := public.get_next_optimal_send_time(v_org, now());
  elsif v_mode = 'at_time' then
    v_send_at := nullif(p_campaign->>'send_at', '')::timestamptz;
    if v_send_at is null or v_send_at < now() - interval '1 minute' or v_send_at > now() + interval '90 days' then
      raise exception 'Pick a time between now and 90 days from now' using errcode = '22023';
    end if;
  else
    raise exception 'Unknown send mode %', v_mode using errcode = '22023';
  end if;

  select coalesce(nullif(settings->>'countryCode', ''), '91') into v_cc from public.organizations where id = v_org;
  for v_lead in select * from public.leads where id = any (v_ids) order by name loop
    v_phone := public.normalize_phone(v_lead.phone, v_cc);
    if v_phone is null then
      v_skip := jsonb_set(v_skip, '{no_phone}', to_jsonb((v_skip->>'no_phone')::integer + 1));
      continue;
    end if;
    if v_lead.status = 'do-not-call' then
      v_skip := jsonb_set(v_skip, '{do_not_call}', to_jsonb((v_skip->>'do_not_call')::integer + 1));
      continue;
    end if;
    v_r := public.build_whatsapp_template(v_tpl, v_values, v_lead, v_uid, true);
    if not (v_r->>'ok')::boolean then
      v_skip := jsonb_set(v_skip, '{missing_value}', to_jsonb((v_skip->>'missing_value')::integer + 1));
      continue;
    end if;
    v_eligible := v_eligible || jsonb_build_array(jsonb_build_object('lead_id', v_lead.id, 'phone', v_phone));
    if jsonb_array_length(v_previews) < 3 then
      v_previews := v_previews || jsonb_build_array(jsonb_build_object(
        'lead_id', v_lead.id, 'lead_name', v_lead.name, 'text', v_r->>'preview_text'));
    end if;
  end loop;

  v_result := jsonb_build_object('will_send', jsonb_array_length(v_eligible), 'skipped', v_skip,
                                 'send_at', v_send_at, 'previews', v_previews);
  if v_dry then
    return v_result;
  end if;
  if jsonb_array_length(v_eligible) = 0 then
    raise exception 'None of the selected leads can be messaged' using errcode = '22023';
  end if;

  insert into public.whatsapp_campaigns (organization_id, name, template_id, variable_values, audience,
                                         send_mode, send_at, skipped, created_by)
  values (v_org, v_name, v_tpl.id, v_values,
          jsonb_build_object('filters', coalesce(p_campaign->'filters', '{}'::jsonb), 'lead_ids', to_jsonb(v_ids)),
          v_mode, v_send_at, v_skip, v_uid)
  returning id into v_cid;

  for v_e in select value from jsonb_array_elements(v_eligible) loop
    insert into public.whatsapp_messages (organization_id, lead_id, user_id, recipient_phone, message_type,
                                          template_name, template_id, campaign_id, variable_values, content,
                                          status, scheduled_at, purpose)
    values (v_org, (v_e->>'lead_id')::uuid, v_uid, v_e->>'phone', 'template',
            v_tpl.name, v_tpl.id, v_cid, v_values, null,
            'scheduled', v_send_at, 'campaign')
    on conflict do nothing;
  end loop;

  return v_result || jsonb_build_object('campaign_id', v_cid);
end
$$;

-- Cancel the not-yet-sent messages of a campaign. Creator or admin.
create or replace function public.cancel_whatsapp_campaign(p_campaign_id uuid)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_c public.whatsapp_campaigns;
  v_n integer;
begin
  select * into v_c from public.whatsapp_campaigns where id = p_campaign_id;
  if not found or v_c.organization_id is distinct from public.current_org_id() then
    raise exception 'Campaign not found' using errcode = 'P0002';
  end if;
  if v_c.created_by <> auth.uid() and not public.is_org_admin() then
    raise exception 'Only the person who scheduled it or an admin can cancel this campaign' using errcode = '42501';
  end if;
  perform set_config('leadmate.actor', auth.uid()::text, true);
  update public.whatsapp_campaigns set cancelled_at = now(), cancelled_by = auth.uid()
   where id = p_campaign_id and cancelled_at is null;
  update public.whatsapp_messages set status = 'cancelled' where campaign_id = p_campaign_id and status = 'scheduled';
  get diagnostics v_n = row_count;
  return jsonb_build_object('cancelled', v_n);
end
$$;

-- "Sync now" (admins). Returns the pending request's id.
create or replace function public.request_whatsapp_template_sync()
returns uuid
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_id  uuid;
begin
  if v_org is null or not public.is_org_admin() then
    raise exception 'Only admins can sync templates' using errcode = '42501';
  end if;
  insert into public.whatsapp_sync_requests (organization_id, reason, requested_by)
  values (v_org, 'manual', auth.uid())
  on conflict (organization_id) where completed_at is null do nothing;
  select id into v_id from public.whatsapp_sync_requests
   where organization_id = v_org and completed_at is null;
  return v_id;
end
$$;

create or replace view public.whatsapp_campaign_stats with (security_invoker = true) as
select c.id as campaign_id, c.organization_id,
  count(m.id)                                                        as total,
  count(m.id) filter (where m.status = 'scheduled')                  as scheduled,
  count(m.id) filter (where m.status in ('sent','delivered','read')) as sent,
  count(m.id) filter (where m.status in ('delivered','read'))        as delivered,
  count(m.id) filter (where m.status = 'read')                       as read,
  count(m.id) filter (where m.replied_at is not null)                as replied,
  count(m.id) filter (where m.status = 'failed')                     as failed,
  count(m.id) filter (where m.status = 'cancelled')                  as cancelled,
  case
    when c.cancelled_at is not null then 'cancelled'
    when count(m.id) filter (where m.status in ('scheduled','pending')
                             or (m.status = 'failed' and m.retry_count < m.max_retries)) = 0 then 'completed'
    when count(m.id) filter (where m.status not in ('scheduled','cancelled')) > 0 then 'sending'
    else 'scheduled'
  end as status
from public.whatsapp_campaigns c
left join public.whatsapp_messages m on m.campaign_id = c.id
group by c.id;

-- -----------------------------------------------------------------------------
-- 5. Changed functions from 09
-- -----------------------------------------------------------------------------

-- Activity log: a function acting without a signed-in user (C3, the form
-- intake) names the actor with set_config('leadmate.actor', <user id>, true).
create or replace function public.log_lead_activity()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_actor uuid := coalesce(auth.uid(), public.leadmate_actor(), new.created_by);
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

-- Website-form intake (backend, service_role). Same as 09 except the first
-- WhatsApp message (automation first, legacy fallback; sent straight away, not
-- in the sending window), the activity actor and `message_skipped` in the result.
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
  v_auto       public.whatsapp_automations;
  v_has_auto   boolean;
  v_tpl        public.whatsapp_templates;
  v_msg_skip   text;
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
  -- Status changes below are credited to the system user in the activity log.
  perform set_config('leadmate.actor', v_cfg.system_user_id::text, true);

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

  -- First WhatsApp message, once per lead. Sent as soon as possible (after the
  -- automation's delay, if any), not held for the sending window: an answer
  -- while the enquiry is fresh matters more. Campaigns keep the window.
  -- New path: the form_lead_created automation with a synced template.
  -- Legacy path (until migration 11): intake_settings.initial_* when the
  -- automation has no template yet (or doesn't exist) and isn't switched off.
  select * into v_auto from public.whatsapp_automations
   where organization_id = v_org and trigger = 'form_lead_created';
  v_has_auto := found;
  if v_has_auto and v_auto.template_id is not null then
    select * into v_tpl from public.whatsapp_templates where id = v_auto.template_id;
    if not v_auto.enabled then
      v_msg_skip := 'automation_off';
    elsif not found or not public.whatsapp_template_sendable(v_tpl) then
      v_msg_skip := 'template_not_sendable';
    elsif v_digits is null then
      v_msg_skip := 'no_phone';
    elsif v_lead_row.status = 'do-not-call' then
      v_msg_skip := 'do_not_call';
    else
      v_send_at := now() + make_interval(mins => v_auto.delay_minutes);
      insert into public.whatsapp_messages (organization_id, lead_id, user_id, recipient_phone, message_type,
                                            template_name, template_id, automation_id, variable_values, content,
                                            status, scheduled_at, purpose)
      values (v_org, v_lead_id, v_cfg.system_user_id, v_phone, 'template',
              v_tpl.name, v_tpl.id, v_auto.id, v_auto.variable_values, null,
              'scheduled', v_send_at, 'initial_outreach')
      on conflict do nothing
      returning id into v_msg_id;
      if v_msg_id is null then
        v_msg_skip := 'already_queued';
      end if;
    end if;
  elsif (not v_has_auto or v_auto.enabled)
        and v_cfg.initial_message_enabled
        and v_cfg.initial_template_name is not null then
    if v_digits is null then
      v_msg_skip := 'no_phone';
    elsif v_lead_row.status = 'do-not-call' then
      v_msg_skip := 'do_not_call';
    else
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
      v_send_at := now();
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
    'message_scheduled_at', case when v_msg_id is not null then v_send_at end,
    'message_skipped', v_msg_skip);
end
$$;

-- -----------------------------------------------------------------------------
-- 6. Row level security and privileges
-- -----------------------------------------------------------------------------

alter table public.whatsapp_auto_fields   enable row level security;
alter table public.whatsapp_templates     enable row level security;
alter table public.whatsapp_automations   enable row level security;
alter table public.whatsapp_campaigns     enable row level security;
alter table public.whatsapp_sync_requests enable row level security;

do $$
declare r record;
begin
  for r in
    select schemaname, tablename, policyname from pg_policies
    where schemaname = 'public' and tablename in (
      'whatsapp_auto_fields','whatsapp_templates','whatsapp_automations','whatsapp_campaigns','whatsapp_sync_requests')
  loop
    execute format('drop policy %I on %I.%I', r.policyname, r.schemaname, r.tablename);
  end loop;
end $$;

create policy wa_auto_fields_select on public.whatsapp_auto_fields for select to authenticated using (true);

-- Templates: members read; admins change only their own settings (column grants below).
create policy wa_templates_select on public.whatsapp_templates for select to authenticated
  using (organization_id = public.current_org_id());
create policy wa_templates_admin_update on public.whatsapp_templates for update to authenticated
  using (organization_id = public.current_org_id() and public.is_org_admin())
  with check (organization_id = public.current_org_id() and public.is_org_admin());

-- Automations: members read; admins create and change.
create policy wa_automations_select on public.whatsapp_automations for select to authenticated
  using (organization_id = public.current_org_id());
create policy wa_automations_admin_insert on public.whatsapp_automations for insert to authenticated
  with check (organization_id = public.current_org_id() and public.is_org_admin());
create policy wa_automations_admin_update on public.whatsapp_automations for update to authenticated
  using (organization_id = public.current_org_id() and public.is_org_admin())
  with check (organization_id = public.current_org_id() and public.is_org_admin());

-- Campaigns and sync requests: members read; writes go through the RPCs.
create policy wa_campaigns_select on public.whatsapp_campaigns for select to authenticated
  using (organization_id = public.current_org_id());
create policy wa_sync_requests_select on public.whatsapp_sync_requests for select to authenticated
  using (organization_id = public.current_org_id());

revoke all on public.whatsapp_auto_fields, public.whatsapp_templates, public.whatsapp_automations,
  public.whatsapp_campaigns, public.whatsapp_sync_requests, public.whatsapp_campaign_stats from anon;
revoke insert, update, delete on public.whatsapp_auto_fields, public.whatsapp_templates, public.whatsapp_automations,
  public.whatsapp_campaigns, public.whatsapp_sync_requests from authenticated;
grant select on public.whatsapp_auto_fields, public.whatsapp_templates, public.whatsapp_automations,
  public.whatsapp_campaigns, public.whatsapp_sync_requests, public.whatsapp_campaign_stats to authenticated;
grant update (variable_settings, hidden) on public.whatsapp_templates to authenticated;
grant insert (organization_id, trigger, template_id, variable_values, enabled) on public.whatsapp_automations to authenticated;
grant update (template_id, variable_values, enabled) on public.whatsapp_automations to authenticated;

-- Functions: Supabase grants EXECUTE to everyone by default.
revoke execute on function public.whatsapp_clean(text)                         from public, anon, authenticated;
revoke execute on function public.whatsapp_jarr(jsonb)                         from public, anon, authenticated;
revoke execute on function public.whatsapp_placeholders(text)                  from public, anon, authenticated;
revoke execute on function public.whatsapp_slot_label(jsonb)                   from public, anon, authenticated;
revoke execute on function public.whatsapp_is_media(jsonb)                     from public, anon, authenticated;
revoke execute on function public.whatsapp_template_sendable(public.whatsapp_templates) from public, anon, authenticated;
revoke execute on function public.whatsapp_template_slots(jsonb)               from public, anon, authenticated;
revoke execute on function public.whatsapp_reconcile_settings(jsonb, jsonb)    from public, anon, authenticated;
revoke execute on function public.whatsapp_templates_check_settings()          from public, anon, authenticated;
revoke execute on function public.validate_whatsapp_values(public.whatsapp_templates, jsonb) from public, anon, authenticated;
revoke execute on function public.whatsapp_auto_value(text, public.leads, uuid) from public, anon, authenticated;
revoke execute on function public.build_whatsapp_template(public.whatsapp_templates, jsonb, public.leads, uuid, boolean)
  from public, anon, authenticated;
revoke execute on function public.whatsapp_automations_check()                 from public, anon, authenticated;
revoke execute on function public.leadmate_actor()                             from public, anon;

revoke execute on function public.sync_whatsapp_templates(uuid, jsonb)         from public, anon, authenticated;
revoke execute on function public.apply_whatsapp_template_event(uuid, text, jsonb) from public, anon, authenticated;
revoke execute on function public.record_whatsapp_inbound(uuid, jsonb)         from public, anon, authenticated;
revoke execute on function public.render_whatsapp_message(uuid)                from public, anon, authenticated;
grant  execute on function public.sync_whatsapp_templates(uuid, jsonb)         to service_role;
grant  execute on function public.apply_whatsapp_template_event(uuid, text, jsonb) to service_role;
grant  execute on function public.record_whatsapp_inbound(uuid, jsonb)         to service_role;
grant  execute on function public.render_whatsapp_message(uuid)                to service_role;

revoke execute on function public.preview_whatsapp_message(uuid, jsonb, uuid)  from public, anon;
revoke execute on function public.queue_whatsapp_campaign(jsonb)               from public, anon;
revoke execute on function public.cancel_whatsapp_campaign(uuid)               from public, anon;
revoke execute on function public.request_whatsapp_template_sync()             from public, anon;
grant  execute on function public.preview_whatsapp_message(uuid, jsonb, uuid)  to authenticated;
grant  execute on function public.queue_whatsapp_campaign(jsonb)               to authenticated;
grant  execute on function public.cancel_whatsapp_campaign(uuid)               to authenticated;
grant  execute on function public.request_whatsapp_template_sync()             to authenticated;
grant  execute on function public.leadmate_actor()                             to authenticated, service_role;

-- Recreated from 09: keep their privileges.
revoke execute on function public.ingest_form_lead(jsonb)                      from public, anon, authenticated;
grant  execute on function public.ingest_form_lead(jsonb)                      to service_role;

-- -----------------------------------------------------------------------------
-- 7. Realtime
-- -----------------------------------------------------------------------------
do $$
declare t text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach t in array array['whatsapp_templates', 'whatsapp_campaigns', 'whatsapp_sync_requests', 'whatsapp_automations'] loop
      if not exists (select 1 from pg_publication_tables
                     where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
        execute format('alter publication supabase_realtime add table public.%I', t);
      end if;
    end loop;
  end if;
end $$;

commit;
