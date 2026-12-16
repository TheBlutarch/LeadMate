-- Security rules and RPCs of migration 09, checked as the real Supabase roles.
-- Run by run.sh against an empty database (baseline 01–08 without seed, then 09).

\set ON_ERROR_STOP 1
set client_min_messages = notice;

-- ---------------------------------------------------------------- helpers
create schema tests;
create function tests.ok(p boolean, msg text) returns void language plpgsql as $$
begin
  if p is not true then raise exception 'FAIL: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function tests.throws(q text, code text, msg text) returns void language plpgsql as $$
begin
  begin
    execute q;
  exception when others then
    if sqlstate = code then raise notice 'ok - %', msg; return; end if;
    raise exception 'FAIL: % (expected %, got % %)', msg, code, sqlstate, sqlerrm;
  end;
  raise exception 'FAIL: % (no error)', msg;
end $$;
create function tests.login(p_uid uuid, p_role text default 'authenticated') returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', p_uid, 'role', p_role)::text, false)
$$;
grant usage on schema tests to anon, authenticated, service_role;
grant execute on all functions in schema tests to anon, authenticated, service_role;

-- ---------------------------------------------------------------- fixtures
-- org 1: admin A, member M, form system user S.  org 2: admin B with one lead.
insert into organizations (id, name) values
  ('10000000-0000-0000-0000-000000000000', 'Org One'),
  ('20000000-0000-0000-0000-000000000000', 'Org Two');
insert into users (id, organization_id, email, full_name, role, is_system) values
  ('10000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-000000000000', 'a@one.test', 'Admin A', 'admin', false),
  ('10000000-0000-0000-0000-00000000000b', '10000000-0000-0000-0000-000000000000', 'm@one.test', 'Member M', 'member', false),
  ('10000000-0000-0000-0000-00000000000c', '10000000-0000-0000-0000-000000000000', 'forms@one.test', 'Website form', 'member', true),
  ('20000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-000000000000', 'b@two.test', 'Admin B', 'admin', false);
insert into leads (id, organization_id, assigned_to, created_by, name, phone) values
  ('20000000-0000-0000-0000-0000000000f1', '20000000-0000-0000-0000-000000000000',
   '20000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-00000000000a', 'Org two lead', '+919000000001');
insert into whatsapp_send_preferences (organization_id, preferred_start_hour, preferred_end_hour, timezone) values
  ('10000000-0000-0000-0000-000000000000', 18, 20, 'Asia/Kolkata');
insert into intake_settings (organization_id, default_assignee_id, system_user_id, initial_template_name, initial_template_params) values
  ('10000000-0000-0000-0000-000000000000', '10000000-0000-0000-0000-00000000000a',
   '10000000-0000-0000-0000-00000000000c', 'leadmate_welcome', '["first_name","practice_name"]');
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data, raw_app_meta_data) values
  ('30000000-0000-0000-0000-000000000001', 'New@Clinic.test', null, '{"full_name":"New Person"}', '{"provider":"google"}'),
  ('30000000-0000-0000-0000-000000000002', 'stranger@x.test', now(), '{}', '{"provider":"email"}');

-- ---------------------------------------------------------------- member M
select tests.login('10000000-0000-0000-0000-00000000000b');
set role authenticated;
do $$
begin
  perform tests.ok((select count(*) from leads) = 0, 'member sees no other-org leads');
  perform tests.ok((select count(*) from users) = 3, 'member sees only own org users');
  perform tests.throws($q$update users set role = 'admin' where id = '10000000-0000-0000-0000-00000000000b'$q$,
                       '42501', 'member cannot promote self');
  perform tests.throws($q$update organizations set name = 'x'$q$, '42501', 'member cannot rename org');
  perform tests.throws($q$insert into activity_log (organization_id, user_id, entity_type, entity_id, action)
                          values ('10000000-0000-0000-0000-000000000000', '10000000-0000-0000-0000-00000000000b', 'x', gen_random_uuid(), 'x')$q$,
                       '42501', 'clients cannot write the activity log');
  update organizations set scripts = '{"opening":"Hi {name}"}';
  perform tests.ok((select scripts->>'opening' from organizations) = 'Hi {name}', 'member can edit shared scripts');

  -- One atomic action; client-supplied org / creator / author are overridden.
  perform apply_changeset(jsonb_build_array(
    jsonb_build_object('table', 'leads', 'op', 'insert', 'row', jsonb_build_object(
      'id', '10000000-0000-0000-0000-0000000000d1', 'name', 'Dr Test', 'phone', '+919800000001',
      'organization_id', '20000000-0000-0000-0000-000000000000', 'created_by', '10000000-0000-0000-0000-00000000000a')),
    jsonb_build_object('table', 'interactions', 'op', 'insert', 'row', jsonb_build_object(
      'lead_id', '10000000-0000-0000-0000-0000000000d1', 'kind', 'cold_call', 'summary', 'Spoke briefly',
      'interaction_date', current_date, 'user_id', '10000000-0000-0000-0000-00000000000a')),
    jsonb_build_object('table', 'tasks', 'op', 'insert', 'row', jsonb_build_object(
      'lead_id', '10000000-0000-0000-0000-0000000000d1', 'type', 'call', 'title', 'Follow up with Dr Test',
      'due_date', current_date + 1))));
  perform tests.ok((select organization_id = '10000000-0000-0000-0000-000000000000'
                       and created_by = '10000000-0000-0000-0000-00000000000b'
                       and assigned_to = '10000000-0000-0000-0000-00000000000b'
                       and contact = '+919800000001' and status = 'new'
                     from leads where id = '10000000-0000-0000-0000-0000000000d1'),
                   'changeset forces org + creator, derives contact');
  perform tests.ok((select user_id = '10000000-0000-0000-0000-00000000000b' from interactions
                     where lead_id = '10000000-0000-0000-0000-0000000000d1'), 'interaction author is the caller');
  perform tests.ok((select last_interaction_at is not null from leads where id = '10000000-0000-0000-0000-0000000000d1'),
                   'last_interaction_at maintained');
  perform tests.ok((select count(*) from activity_log where entity_id = '10000000-0000-0000-0000-0000000000d1') = 1,
                   'activity logged by trigger');

  perform tests.throws($q$select apply_changeset('[
      {"table":"tasks","op":"insert","row":{"id":"10000000-0000-0000-0000-0000000000e1","lead_id":"10000000-0000-0000-0000-0000000000d1","type":"call","title":"x","due_date":"2026-12-16"}},
      {"table":"leads","op":"update","id":"20000000-0000-0000-0000-0000000000f1","row":{"name":"hacked"}}]')$q$,
                       'P0002', 'cannot update another org''s lead');
  perform tests.ok(not exists (select 1 from tasks where id = '10000000-0000-0000-0000-0000000000e1'),
                   'failed changeset leaves nothing behind');
  perform tests.throws($q$select apply_changeset('[{"table":"leads","op":"insert","row":{"name":"x","assigned_to":"20000000-0000-0000-0000-00000000000a"}}]')$q$,
                       '42501', 'cannot assign a lead to another org''s user');
  perform tests.throws($q$select apply_changeset('[{"table":"leads","op":"delete","id":"10000000-0000-0000-0000-0000000000d1"}]')$q$,
                       'P0002', 'member cannot delete leads');
  perform tests.throws($q$select apply_changeset('[{"table":"users","op":"insert","row":{}}]')$q$,
                       '22023', 'unknown tables rejected');
  perform tests.throws($q$select invite_member('x@y.test')$q$, '42501', 'member cannot invite');
  perform tests.throws($q$select ingest_form_lead('{}')$q$, '42501', 'app users cannot call ingest_form_lead');
  perform tests.ok((select count(*) from user_task_summary) = 2, 'summary view: own org, people only');
  perform tests.ok((select due_tasks from user_task_summary where user_id = '10000000-0000-0000-0000-00000000000b') = 0,
                   'summary view counts');
end $$;
reset role;

-- ---------------------------------------------------------------- org 2 admin, anon
select tests.login('20000000-0000-0000-0000-00000000000a');
set role authenticated;
do $$ begin
  perform tests.ok((select count(*) from leads) = 1, 'org 2 sees only its own lead');
  perform tests.ok(not exists (select 1 from activity_log where organization_id <> '20000000-0000-0000-0000-000000000000'),
                   'org 2 sees none of org 1''s activity');
end $$;
reset role;

select set_config('request.jwt.claims', '{"role":"anon"}', false);
set role anon;
do $$ begin
  perform tests.throws('select * from leads', '42501', 'anon cannot read leads');
  perform tests.throws('select * from invitations', '42501', 'anon cannot read invitations');
  perform tests.throws('select claim_membership()', '42501', 'anon cannot call RPCs');
end $$;
reset role;

-- ---------------------------------------------------------------- admin A, invitations
select tests.login('10000000-0000-0000-0000-00000000000a');
set role authenticated;
do $$ begin
  perform invite_member(' New@Clinic.test ', 'member');
  perform tests.ok((select count(*) from invitations where email = 'new@clinic.test') = 1, 'admin invites by email');
  perform tests.throws($q$select admin_update_member('10000000-0000-0000-0000-00000000000a', 'member', true)$q$,
                       '23514', 'last admin cannot be demoted');
end $$;
reset role;

select tests.login('30000000-0000-0000-0000-000000000001');
set role authenticated;
do $$ begin
  perform tests.ok(claim_membership() is null, 'unverified email does not claim an invite');
end $$;
reset role;
update auth.users set email_confirmed_at = now() where id = '30000000-0000-0000-0000-000000000001';
set role authenticated;
do $$
declare v jsonb := claim_membership();
begin
  perform tests.ok(v->>'organization_id' = '10000000-0000-0000-0000-000000000000' and v->>'role' = 'member'
                   and v->>'full_name' = 'New Person', 'verified invitee becomes a member');
  perform tests.ok(claim_membership()->>'id' = '30000000-0000-0000-0000-000000000001', 'claim is repeatable');
  perform tests.ok((select count(*) from leads) = 1, 'new member sees the org''s leads');
end $$;
reset role;
select tests.login('30000000-0000-0000-0000-000000000002');
set role authenticated;
do $$ begin
  perform tests.ok(claim_membership() is null, 'uninvited user gets no access');
  perform tests.ok((select count(*) from leads) = 0, 'uninvited user sees nothing');
end $$;
reset role;

-- ---------------------------------------------------------------- send window (Asia/Kolkata, 18–20)
do $$
declare o uuid := '10000000-0000-0000-0000-000000000000';
begin
  perform tests.ok(get_next_optimal_send_time(o, '2026-12-15 10:00+05:30') = '2026-12-15 18:00+05:30', 'morning → 6 PM IST same day');
  perform tests.ok(get_next_optimal_send_time(o, '2026-12-15 19:00+05:30') = '2026-12-15 19:00+05:30', 'inside window → now');
  perform tests.ok(get_next_optimal_send_time(o, '2026-12-15 21:00+05:30') = '2026-12-16 18:00+05:30', 'late → 6 PM IST next day');
  update whatsapp_send_preferences set allowed_days = '{1,2,3,4,5}' where organization_id = o;
  perform tests.ok(get_next_optimal_send_time(o, '2026-12-18 21:00+05:30') = '2026-12-21 18:00+05:30', 'Friday night → Monday 6 PM (weekdays only)');
  update whatsapp_send_preferences set allowed_days = null where organization_id = o;
end $$;

-- ---------------------------------------------------------------- form intake (backend, service_role)
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
do $$
declare
  o   uuid := '10000000-0000-0000-0000-000000000000';
  r   jsonb;
  r2  jsonb;
  m   whatsapp_messages;
  lid uuid;
begin
  r := ingest_form_lead(jsonb_build_object(
    'organization_id', o, 'source', 'opnforms', 'form_id', 'f1', 'submission_id', 'sub-1',
    'lead', jsonb_build_object('name', 'Rao Skin Clinic', 'contact_name', 'Dr. Priya Rao', 'practice_name', 'Rao Skin Clinic',
                               'phone', '98765 00001', 'interest', 'Online OPD', 'specialty', 'Dermatology'),
    'form_data', jsonb_build_object('city', 'Pune')));
  lid := (r->>'lead_id')::uuid;
  perform tests.ok(r->>'status' = 'created' and r->>'task_id' is not null and r->>'message_id' is not null, 'form lead created');
  perform tests.ok((select phone = '+919876500001' and source = 'opnforms' and status = 'new'
                       and assigned_to = '10000000-0000-0000-0000-00000000000a'
                       and created_by = '10000000-0000-0000-0000-00000000000c' and form_data->>'city' = 'Pune'
                     from leads where id = lid), 'lead fields, assignee, system creator');
  perform tests.ok((select due_date = (now() at time zone 'Asia/Kolkata')::date and type = 'call'
                     from tasks where id = (r->>'task_id')::uuid), 'first call due today (org timezone)');
  select * into m from whatsapp_messages where id = (r->>'message_id')::uuid;
  perform tests.ok(m.recipient_phone = '+919876500001' and m.status = 'scheduled' and m.purpose = 'initial_outreach'
                   and m.message_type = 'template' and m.template_name = 'leadmate_welcome'
                   and m.content #>> '{template,components,0,parameters,0,text}' = 'Priya'
                   and m.content #>> '{template,components,0,parameters,1,text}' = 'Rao Skin Clinic'
                   and m.content #>> '{template,language,code}' = 'en', 'welcome template queued');
  perform tests.ok(m.scheduled_at = get_next_optimal_send_time(o, m.created_at), 'queued for the sending window');

  r2 := ingest_form_lead(jsonb_build_object('organization_id', o, 'submission_id', 'sub-1',
                                            'lead', jsonb_build_object('name', 'X', 'phone', '1')));
  perform tests.ok(r2->>'status' = 'replayed' and r2->>'lead_id' = lid::text, 'same submission is processed once');

  update leads set status = 'not-interested' where id = lid;
  update tasks set is_done = true where lead_id = lid;
  r2 := ingest_form_lead(jsonb_build_object('organization_id', o, 'submission_id', 'sub-2',
          'lead', jsonb_build_object('name', 'Priya', 'phone', '+91 98765-00001', 'email', 'Priya@Rao.test')));
  perform tests.ok(r2->>'status' = 'duplicate' and r2->>'lead_id' = lid::text and r2->>'message_id' is null,
                   'resubmission matches the existing lead, no second welcome message');
  perform tests.ok((select status = 'follow-up' and email = 'priya@rao.test' from leads where id = lid),
                   'cold lead reopened, blank email filled');
  perform tests.ok((select count(*) from tasks where lead_id = lid and not is_done and type = 'call') = 1, 'new call task');
  perform tests.ok((select count(*) from interactions where lead_id = lid and kind = 'form_submission') = 2, 'both submissions logged');

  r2 := ingest_form_lead(jsonb_build_object('organization_id', o, 'submission_id', 'sub-3',
          'lead', jsonb_build_object('name', 'Mail Only', 'email', 'only@mail.test')));
  perform tests.ok(r2->>'status' = 'created' and r2->>'message_id' is null, 'email-only lead: no WhatsApp message');
  perform tests.throws($q$select ingest_form_lead('{"organization_id":"10000000-0000-0000-0000-000000000000","submission_id":"sub-4","lead":{"name":"Nobody"}}')$q$,
                       '22023', 'phone or email required');
end $$;
reset role;

-- ---------------------------------------------------------------- member cancels the queued message
select tests.login('10000000-0000-0000-0000-00000000000b');
set role authenticated;
do $$
declare v_n integer;
begin
  perform tests.throws($q$update whatsapp_messages set status = 'sent'$q$, '42501', 'member cannot mark messages sent');
  perform tests.throws($q$update whatsapp_messages set error_message = 'x'$q$, '42501', 'member cannot edit message fields');
  update whatsapp_messages set status = 'cancelled' where status = 'scheduled';
  get diagnostics v_n = row_count;
  perform tests.ok(v_n = 1, 'member can cancel a scheduled message');
end $$;
reset role;

\echo 'SQL tests: all passed'
