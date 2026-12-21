-- Migration 10: WhatsApp templates, automations, campaigns and replies.
-- Run by run.sh after 10_tests.sql, on the same database: reuses its helpers
-- (schema `tests`) and fixtures (org 1: admin A, member M, system user S).
-- Test numbers refer to docs/whatsapp-templates-campaigns.md §6.1.

\set ON_ERROR_STOP 1
set client_min_messages = notice;

-- ---------------------------------------------------------------- fixtures
-- Org 1 leads: L1 form lead (assigned M, no specialty), L2 unnamed (assigned M,
-- created by A), L3 no phone, L4 do-not-call, L5 assigned to admin A.
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
insert into leads (id, organization_id, assigned_to, created_by, name, phone, instagram, status, specialty, location, form_data) values
  ('10000000-0000-0000-0000-0000000001a1', '10000000-0000-0000-0000-000000000000', '10000000-0000-0000-0000-00000000000b',
   '10000000-0000-0000-0000-00000000000b', 'Rao Skin Clinic', '+919811100001', null, 'new', null, 'Pune',
   '{"contact_name":"Dr. Priya   Rao","practice_name":"Rao Skin Clinic"}'),
  ('10000000-0000-0000-0000-0000000001a2', '10000000-0000-0000-0000-000000000000', '10000000-0000-0000-0000-00000000000b',
   '10000000-0000-0000-0000-00000000000a', 'Unnamed lead', '+919811100002', null, 'new', 'Dermatology', null, null),
  ('10000000-0000-0000-0000-0000000001a3', '10000000-0000-0000-0000-000000000000', '10000000-0000-0000-0000-00000000000b',
   '10000000-0000-0000-0000-00000000000b', 'Insta Only', null, '@insta.only', 'new', null, null, null),
  ('10000000-0000-0000-0000-0000000001a4', '10000000-0000-0000-0000-000000000000', '10000000-0000-0000-0000-00000000000b',
   '10000000-0000-0000-0000-00000000000b', 'DNC Lead', '+919811100004', null, 'do-not-call', null, null, null),
  ('10000000-0000-0000-0000-0000000001a5', '10000000-0000-0000-0000-000000000000', '10000000-0000-0000-0000-00000000000a',
   '10000000-0000-0000-0000-00000000000a', 'Admin Lead', '+919811100005', null, 'new', null, null, null);

create table tests.tpl (payload jsonb);
insert into tests.tpl values ($json$[
  {"id":"9001","name":"opd_offer","language":"en","status":"APPROVED","category":"MARKETING","parameter_format":"NAMED",
   "components":[
     {"type":"BODY","text":"Hi! I'm {{teammate_name_auto}} from MedCortico. Our Online OPD setup is available at ₹{{price}}/month.\nReply YES to get started or STOP to opt out.",
      "example":{"body_text_named_params":[{"param_name":"teammate_name_auto","example":"Rahul"},{"param_name":"price","example":"4999"}]}},
     {"type":"FOOTER","text":"MedCortico"}]},
  {"id":"9002","name":"opd_offer_v1","language":"en","status":"APPROVED","category":"MARKETING","parameter_format":"NAMED",
   "components":[{"type":"BODY","text":"Hi {{first_name}}! I'm {{teammate_name}} from MedCortico."}]},
  {"id":"9003","name":"bad_auto","language":"en","status":"APPROVED","category":"MARKETING",
   "components":[{"type":"BODY","text":"Hello from {{clinic_city_auto}}"}]},
  {"id":"9004","name":"media_btn","language":"en","status":"APPROVED","category":"MARKETING","parameter_format":"POSITIONAL",
   "components":[
     {"type":"HEADER","format":"IMAGE","example":{"header_handle":["https://x"]}},
     {"type":"BODY","text":"Code {{2}} for {{1}}","example":{"body_text":[["Priya","SAVE10"]]}},
     {"type":"BUTTONS","buttons":[
       {"type":"QUICK_REPLY","text":"Yes"},
       {"type":"URL","text":"Open","url":"https://x.com/{{1}}","example":["https://x.com/abc"]},
       {"type":"COPY_CODE","example":"SAVE10"}]}]},
  {"id":"9005","name":"carousel_promo","language":"en","status":"APPROVED","category":"MARKETING",
   "components":[{"type":"BODY","text":"Look"},{"type":"CAROUSEL","cards":[]}]},
  {"id":"9006","name":"header_auto","language":"en","status":"APPROVED","category":"MARKETING","parameter_format":"NAMED",
   "components":[{"type":"HEADER","format":"TEXT","text":"Hi {{first_name_auto}}"},{"type":"BODY","text":"Price {{price}}"}]},
  {"id":"9007","name":"otp_tpl","language":"en","status":"APPROVED","category":"AUTHENTICATION",
   "components":[{"type":"BODY","text":"{{1}} is your code"}]},
  {"id":"9008","name":"spec_tpl","language":"en","status":"APPROVED","category":"MARKETING","parameter_format":"NAMED",
   "components":[{"type":"BODY","text":"About {{specialty_auto}}: {{note}}"}]},
  {"id":"9009","name":"opd_first_contact","language":"en","status":"APPROVED","category":"MARKETING",
   "components":[{"type":"BODY","text":"Hello! {{1}} from MedCortico here. Plans start at {{2}}/month.",
                  "example":{"body_text":[["Dr. Kanishk Ghonge","500"]]}}]},
  {"id":"9010","name":"contact_tpl","language":"en","status":"APPROVED","category":"UTILITY","parameter_format":"NAMED",
   "components":[{"type":"BODY","text":"Dear {{contact_name_auto}}"}]},
  {"id":"9011","name":"pending_tpl","language":"en","status":"PENDING","category":"MARKETING","parameter_format":"NAMED",
   "components":[{"type":"BODY","text":"x {{y}}"}]}
]$json$);

create function tests.tid(p_name text) returns uuid language sql as $$
  select id from whatsapp_templates where organization_id = '10000000-0000-0000-0000-000000000000' and name = p_name
$$;
create function tests.slot(p_name text, p_key text) returns jsonb language sql as $$
  select s from whatsapp_templates t, jsonb_array_elements(t.slots) s
   where t.id = tests.tid(p_name) and s->>'key' = p_key
$$;
grant execute on all functions in schema tests to anon, authenticated, service_role;
grant select on tests.tpl to service_role;

-- ---------------------------------------------------------------- migration side effects
do $$ begin
  perform tests.ok((select full_name from users where id = '10000000-0000-0000-0000-00000000000c') = 'MedCortico Bot',
                   'system user renamed MedCortico Bot');
  perform tests.ok((select count(*) from whatsapp_automations
                     where organization_id = '10000000-0000-0000-0000-000000000000'
                       and trigger = 'form_lead_created' and template_id is null and enabled) = 1,
                   'data step: intake org got an empty first-message rule');
end $$;

-- ---------------------------------------------------------------- sync (backend)
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
do $$
declare o uuid := '10000000-0000-0000-0000-000000000000'; r jsonb;
begin
  r := sync_whatsapp_templates(o, (select payload from tests.tpl));
  perform tests.ok(r = '{"added":11,"updated":0,"removed":0,"unsupported":3}', 'C1 first sync counts: ' || r::text);

  -- 1. the _auto rule
  perform tests.ok(tests.slot('opd_offer', 'teammate_name_auto') @> '{"fill":"auto","auto_field":"teammate_name_auto","component":"body"}'
                   and tests.slot('opd_offer', 'price') @> '{"fill":"manual","example":"4999"}'
                   and (select parameter_format = 'named' and variable_settings = '{"price":{"default":null}}'
                          from whatsapp_templates where id = tests.tid('opd_offer')),
                   '1. {{x_auto}} is auto, {{price}} manual with example, default null');
  -- 2. no name-matching
  perform tests.ok(tests.slot('opd_offer_v1', 'teammate_name')->>'fill' = 'manual'
                   and tests.slot('opd_offer_v1', 'first_name')->>'fill' = 'manual',
                   '2. {{teammate_name}} / {{first_name}} stay manual');
  -- 3. unknown auto name
  perform tests.ok((select not supported and unsupported_reason like '%{{clinic_city_auto}}%'
                      from whatsapp_templates where id = tests.tid('bad_auto')),
                   '3. unknown _auto name makes the template unsupported');
  -- 4. only named header/body text can be auto
  perform tests.ok(tests.slot('header_auto', 'header.first_name_auto') @> '{"fill":"auto","component":"header"}'
                   and tests.slot('media_btn', 'header.media') @> '{"fill":"manual","kind":"image"}'
                   and tests.slot('media_btn', 'button.1')->>'fill' = 'manual',
                   '4. header text auto; media and buttons manual');
  -- 5. positional
  perform tests.ok(tests.slot('opd_first_contact', '1') @> '{"fill":"manual","example":"Dr. Kanishk Ghonge"}'
                   and tests.slot('opd_first_contact', '2') @> '{"example":"500"}'
                   and (select parameter_format from whatsapp_templates where id = tests.tid('opd_first_contact')) = 'positional',
                   '5. positional {{1}} {{2}}: manual, examples, format derived');
  -- 6. media header + buttons
  perform tests.ok(tests.slot('media_btn', 'button.1') @> '{"kind":"url_suffix","index":1,"example":"https://x.com/abc"}'
                   and tests.slot('media_btn', 'button.2') @> '{"kind":"coupon_code","index":2}'
                   and tests.slot('media_btn', 'button.0') is null
                   and (select jsonb_agg(s->>'key') from whatsapp_templates t, jsonb_array_elements(t.slots) s
                         where t.id = tests.tid('media_btn')) = '["header.media","2","1","button.1","button.2"]',
                   '6. image header, URL and coupon buttons (0-based), quick reply ignored, header→body→buttons');
  -- 7. unsupported shapes
  perform tests.ok((select unsupported_reason from whatsapp_templates where id = tests.tid('carousel_promo')) = 'CAROUSEL is not supported'
                   and (select unsupported_reason from whatsapp_templates where id = tests.tid('otp_tpl')) = 'Authentication templates are not supported',
                   '7. carousel and authentication templates unsupported');
  perform tests.throws($q$select sync_whatsapp_templates('10000000-0000-0000-0000-000000000000', '{}')$q$,
                       '22023', 'C1 rejects a non-array');
end $$;
reset role;

-- ---------------------------------------------------------------- admin settings (10)
select tests.login('10000000-0000-0000-0000-00000000000a');
set role authenticated;
do $$ begin
  update whatsapp_templates set variable_settings = '{"price":{"default":" 4,999 "}}' where id = tests.tid('opd_offer');
  perform tests.ok((select variable_settings from whatsapp_templates where id = tests.tid('opd_offer')) = '{"price":{"default":"4,999"}}',
                   '10. admin sets a default (trimmed)');
  update whatsapp_templates set variable_settings = '{"teammate_name":{"default":"Rahul"}}' where id = tests.tid('opd_offer_v1');
  perform tests.ok((select variable_settings from whatsapp_templates where id = tests.tid('opd_offer_v1'))
                   = '{"first_name":{"default":null},"teammate_name":{"default":"Rahul"}}', '10. missing manual keys get a null default');
  perform tests.throws($q$update whatsapp_templates set variable_settings = '{"teammate_name_auto":{"default":"x"}}' where name = 'opd_offer'$q$,
                       '22023', '10. no default for an auto slot');
  perform tests.throws($q$update whatsapp_templates set variable_settings = '{"price":{"default":"cheap_auto"}}' where name = 'opd_offer'$q$,
                       '22023', '10. a default cannot end in _auto');
  perform tests.throws($q$update whatsapp_templates set variable_settings = '{"pricee":{"default":"1"}}' where name = 'opd_offer'$q$,
                       '22023', '10. unknown variable');
  perform tests.throws($q$update whatsapp_templates set variable_settings = '{"header.media":{"default":"http://x.com/a.jpg"}}' where name = 'media_btn'$q$,
                       '22023', '10. media default must be https');
  update whatsapp_templates set variable_settings = '{"header.media":{"default":"https://x.com/a.jpg"}}' where id = tests.tid('media_btn');
  update whatsapp_templates set hidden = true where id = tests.tid('pending_tpl');
  perform tests.throws($q$update whatsapp_templates set name = 'x'$q$, '42501', '10. admins cannot edit synced columns');
  perform tests.throws($q$update whatsapp_automations set template_id = (select id from whatsapp_templates where name = 'opd_offer'),
                          variable_values = '{"teammate_name_auto":"x"}'$q$, '22023', '11. automation: auto slot key rejected');
  perform tests.throws($q$update whatsapp_automations set template_id = (select id from whatsapp_templates where name = 'opd_offer'),
                          variable_values = '{"price":"x_auto"}'$q$, '22023', '11. automation: value ending in _auto rejected');
  perform tests.throws($q$update whatsapp_automations set template_id = (select id from whatsapp_templates where name = 'pending_tpl')$q$,
                       '22023', 'automation: template must be sendable');
end $$;
reset role;

select tests.login('10000000-0000-0000-0000-00000000000b');
set role authenticated;
do $$ begin
  update whatsapp_templates set variable_settings = '{"price":{"default":"1"}}' where name = 'opd_offer';
  perform tests.ok((select variable_settings->'price'->>'default' from whatsapp_templates where id = tests.tid('opd_offer')) = '4,999',
                   '10. a member''s settings update changes nothing');
  perform tests.throws($q$update whatsapp_templates set name = 'x'$q$, '42501', '10. member cannot edit synced columns');
  perform tests.throws($q$insert into whatsapp_campaigns (organization_id, name, template_id, variable_values, audience, send_mode, send_at, created_by)
                          values ('10000000-0000-0000-0000-000000000000','x',(select id from whatsapp_templates limit 1),'{}','{}','next_window',now(),
                                  '10000000-0000-0000-0000-00000000000b')$q$, '42501', 'campaigns only through the RPC');
  perform tests.throws($q$select request_whatsapp_template_sync()$q$, '42501', 'member cannot request a sync');
  perform tests.throws($q$select sync_whatsapp_templates('10000000-0000-0000-0000-000000000000', '[]')$q$, '42501', 'app users cannot call C1');
  perform tests.throws($q$select render_whatsapp_message(gen_random_uuid())$q$, '42501', 'app users cannot call C4');
  perform tests.ok((select count(*) from whatsapp_auto_fields) = 11, 'members read the auto fields');
  perform tests.throws($q$select queue_whatsapp_campaign(jsonb_build_object('template_id', (select id from whatsapp_templates where name = 'opd_offer'),
                          'variable_values', '{"teammate_name_auto":"x"}'::jsonb, 'lead_ids', '["10000000-0000-0000-0000-0000000001a1"]'::jsonb, 'dry_run', true))$q$,
                       '22023', '11. campaign: auto slot key rejected');
end $$;
reset role;

-- ---------------------------------------------------------------- re-sync (8, 9)
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
do $$
declare o uuid := '10000000-0000-0000-0000-000000000000'; r jsonb; v jsonb;
begin
  -- opd_offer_v1 gains {{city}}; carousel_promo is gone.
  select jsonb_agg(case when e->>'name' = 'opd_offer_v1'
                        then jsonb_set(e, '{components,0,text}', '"Hi {{first_name}}! I''m {{teammate_name}} from MedCortico in {{city}}."')
                        else e end)
    into v from jsonb_array_elements((select payload from tests.tpl)) e where e->>'name' <> 'carousel_promo';
  r := sync_whatsapp_templates(o, v);
  perform tests.ok(r = '{"added":0,"updated":10,"removed":1,"unsupported":2}', '8. re-sync counts: ' || r::text);
  perform tests.ok((select removed_at is not null from whatsapp_templates where id = tests.tid('carousel_promo')), '8. missing template marked removed');
  perform tests.ok((select variable_settings from whatsapp_templates where id = tests.tid('opd_offer_v1'))
                   = '{"city":{"default":null},"first_name":{"default":null},"teammate_name":{"default":"Rahul"}}',
                   '9. new {{city}} slot gets a null default; existing defaults kept');
  perform tests.ok((select variable_settings->'price'->>'default' from whatsapp_templates where id = tests.tid('opd_offer')) = '4,999'
                   and (select hidden from whatsapp_templates where id = tests.tid('pending_tpl')),
                   '8. defaults and hidden survive a sync');
  r := sync_whatsapp_templates(o, (select payload from tests.tpl));
  perform tests.ok((select removed_at is null from whatsapp_templates where id = tests.tid('carousel_promo'))
                   and (select variable_settings from whatsapp_templates where id = tests.tid('opd_offer_v1'))
                       = '{"first_name":{"default":null},"teammate_name":{"default":"Rahul"}}',
                   '8. template back → not removed; dropped slot''s entry removed');
end $$;
reset role;

-- ---------------------------------------------------------------- rendering (12–15, 28)
create function tests.msg(p_tpl text, p_lead text, p_values jsonb) returns uuid language sql as $$
  insert into whatsapp_messages (organization_id, lead_id, recipient_phone, message_type, template_name, template_id,
                                 variable_values, status, scheduled_at)
  values ('10000000-0000-0000-0000-000000000000', ('10000000-0000-0000-0000-0000000001' || p_lead)::uuid, '+919811100000',
          'template', p_tpl, tests.tid(p_tpl), p_values, 'pending', now())
  returning id
$$;

do $$
declare r jsonb; m uuid;
begin
  -- 12. named
  r := render_whatsapp_message(tests.msg('opd_offer', 'a1', '{"price":"4,999"}'));
  perform tests.ok(r->>'ok' = 'true' and r->>'hold' = 'false'
                   and r->'template' = jsonb_build_object('name', 'opd_offer', 'language', '{"code":"en"}'::jsonb, 'components', jsonb_build_array(
                         jsonb_build_object('type', 'body', 'parameters', jsonb_build_array(
                           '{"type":"text","parameter_name":"teammate_name_auto","text":"Member M"}'::jsonb,
                           '{"type":"text","parameter_name":"price","text":"4,999"}'::jsonb))))
                   and r->'values' = '{"teammate_name_auto":"Member M","price":"4,999"}'
                   and r->>'preview_text' = E'Hi! I''m Member M from MedCortico. Our Online OPD setup is available at ₹4,999/month.\nReply YES to get started or STOP to opt out.\n\nMedCortico',
                   '12. named render: parameter_name, auto teammate, preview with footer');
  -- 12. positional (the real first-contact template)
  r := render_whatsapp_message(tests.msg('opd_first_contact', 'a1', '{"1":"Dr. Kanishk Ghonge","2":"500"}'));
  perform tests.ok(r->'template'->'components' = '[{"type":"body","parameters":[{"type":"text","text":"Dr. Kanishk Ghonge"},{"type":"text","text":"500"}]}]'
                   and r->>'preview_text' = 'Hello! Dr. Kanishk Ghonge from MedCortico here. Plans start at 500/month.',
                   '12. positional render: no parameter_name');
  -- positional order, media header, buttons
  r := render_whatsapp_message(tests.msg('media_btn', 'a1', '{"1":"Priya","2":"SAVE10","button.1":"abc","button.2":" SAVE10 "}'));
  perform tests.ok(r->'template'->'components' = $j$[
      {"type":"header","parameters":[{"type":"image","image":{"link":"https://x.com/a.jpg"}}]},
      {"type":"body","parameters":[{"type":"text","text":"Priya"},{"type":"text","text":"SAVE10"}]},
      {"type":"button","sub_type":"url","index":"1","parameters":[{"type":"text","text":"abc"}]},
      {"type":"button","sub_type":"copy_code","index":"2","parameters":[{"type":"coupon_code","coupon_code":"SAVE10"}]}]$j$,
                   'positional body in number order; image default; URL + coupon buttons');
  -- 13. auto fields
  r := render_whatsapp_message(tests.msg('spec_tpl', 'a1', '{"note":"x"}'));
  perform tests.ok(r->>'ok' = 'false' and r->>'hold' = 'false' and r->>'error' like 'No value for {{specialty_auto}} (Specialty)%',
                   '13. empty specialty → not ok, names the variable');
  r := render_whatsapp_message(tests.msg('spec_tpl', 'a2', '{"note":"x"}'));
  perform tests.ok(r->>'preview_text' = 'About Dermatology: x', '13. specialty filled');
  r := render_whatsapp_message(tests.msg('header_auto', 'a1', '{"price":"1"}'));
  perform tests.ok(r->'template'->'components'->0 = '{"type":"header","parameters":[{"type":"text","parameter_name":"first_name_auto","text":"Priya"}]}',
                   '13. first_name_auto: "Dr. Priya Rao" → Priya (header)');
  r := render_whatsapp_message(tests.msg('header_auto', 'a2', '{"price":"1"}'));
  perform tests.ok(r->'values'->>'header.first_name_auto' = 'Doctor', '13. unnamed lead → Doctor');
  r := render_whatsapp_message(tests.msg('contact_tpl', 'a1', '{}'));
  perform tests.ok(r->'values'->>'contact_name_auto' = 'Dr. Priya Rao', '28. auto values are cleaned (double spaces collapsed)');
  -- 14. older template: typed values only
  r := render_whatsapp_message(tests.msg('opd_offer_v1', 'a1', '{"teammate_name":"Rahul","first_name":"P"}'));
  perform tests.ok(r->>'preview_text' = 'Hi P! I''m Rahul from MedCortico.', '14. {{teammate_name}} uses the typed value');
  -- 15. paused / rejected (via C2)
  m := tests.msg('header_auto', 'a1', '{"price":"1"}');
  r := apply_whatsapp_template_event('10000000-0000-0000-0000-000000000000', 'message_template_status_update',
         '{"event":"PAUSED","message_template_id":9006,"message_template_name":"header_auto","message_template_language":"en","other_info":{"title":"paused","description":"Paused for 6 hours"}}');
  perform tests.ok(r = '{"matched":true,"sync_requested":true}', '24. C2 matches by provider id');
  perform tests.ok((select status = 'PAUSED' and status_reason = 'Paused for 6 hours' from whatsapp_templates where id = tests.tid('header_auto'))
                   and exists (select 1 from whatsapp_sync_requests where organization_id = '10000000-0000-0000-0000-000000000000'
                                 and reason = 'template_event' and completed_at is null),
                   '24. PAUSED stored, sync requested');
  r := render_whatsapp_message(m);
  perform tests.ok(r->>'ok' = 'false' and r->>'hold' = 'true', '15. paused template → hold');
  perform apply_whatsapp_template_event('10000000-0000-0000-0000-000000000000', 'message_template_status_update',
         '{"event":"REJECTED","message_template_name":"header_auto","message_template_language":"en","reason":"INVALID_FORMAT"}');
  r := render_whatsapp_message(m);
  perform tests.ok(r->>'hold' = 'false' and r->>'error' = 'Template header_auto is REJECTED', '15. rejected → error, no hold');
  perform apply_whatsapp_template_event('10000000-0000-0000-0000-000000000000', 'message_template_status_update',
         '{"event":"APPROVED","message_template_id":9006}');
  perform apply_whatsapp_template_event('10000000-0000-0000-0000-000000000000', 'message_template_status_update',
         '{"event":"FLAGGED","message_template_id":9006,"disable_info":{"disable_date":"1767225600"}}');
  perform tests.ok((select status = 'APPROVED' and status_reason is null and flagged_disable_date = '1767225600'
                      from whatsapp_templates where id = tests.tid('header_auto')), '24. APPROVED then FLAGGED');
  perform apply_whatsapp_template_event('10000000-0000-0000-0000-000000000000', 'template_category_update',
         '{"message_template_id":9010,"previous_category":"UTILITY","new_category":"MARKETING"}');
  perform tests.ok((select category from whatsapp_templates where id = tests.tid('contact_tpl')) = 'MARKETING', '24. category update');
  perform tests.ok((apply_whatsapp_template_event('10000000-0000-0000-0000-000000000000', 'message_template_status_update',
                      '{"event":"APPROVED","message_template_id":1}'))->>'matched' = 'false', '24. unknown template: matched=false');
  perform tests.ok((select count(*) from whatsapp_sync_requests where completed_at is null) = 1, '24. one pending sync request');
  -- not a template message
  r := render_whatsapp_message((select id from whatsapp_messages where template_id is null limit 1));
  perform tests.ok(r->>'error' = 'Not a template message', 'C4: legacy row is not rendered');
end $$;

-- ---------------------------------------------------------------- previews (28) and sync requests
select tests.login('10000000-0000-0000-0000-00000000000b');
set role authenticated;
do $$
declare r jsonb;
begin
  r := preview_whatsapp_message(tests.tid('opd_offer'), '{"price":"Dr.\n  Priya   Rao"}', '10000000-0000-0000-0000-0000000001a1');
  perform tests.ok(r->'values'->>'price' = 'Dr. Priya Rao' and r->>'preview_text' like '%₹Dr. Priya Rao/month%'
                   and r->'template'->'components'->0->'parameters'->1->>'text' = 'Dr. Priya Rao',
                   '28. manual value cleaned in template, values and preview');
  r := preview_whatsapp_message(tests.tid('opd_offer'), '{"price":"   "}', '10000000-0000-0000-0000-0000000001a1');
  perform tests.ok(r->>'ok' = 'false' and r->'errors' ? 'Enter a value for {{price}}', '28. whitespace-only value → missing value');
  r := preview_whatsapp_message(tests.tid('opd_offer_v1'), '{}', '10000000-0000-0000-0000-0000000001a1');
  perform tests.ok(r->'errors' = '["Enter a value for {{first_name}}"]', 'preview: defaults used, every error listed');
  perform tests.throws($q$select preview_whatsapp_message((select id from whatsapp_templates where name = 'opd_offer'), '{}',
                          '20000000-0000-0000-0000-0000000000f1')$q$, '42501', 'preview: other org''s lead refused');
end $$;
reset role;
select tests.login('10000000-0000-0000-0000-00000000000a');
set role authenticated;
do $$ begin
  perform tests.ok(request_whatsapp_template_sync() = (select id from whatsapp_sync_requests where completed_at is null),
                   'admin "Sync now" returns the pending request');
end $$;
reset role;

-- ---------------------------------------------------------------- first message (16, 17, 26)
-- Fresh org-1 leads from the form; legacy template from 10_tests ("leadmate_welcome").
create function tests.ingest(p_sub text, p_phone text) returns jsonb language sql as $$
  select ingest_form_lead(jsonb_build_object('organization_id', '10000000-0000-0000-0000-000000000000', 'submission_id', p_sub,
    'lead', jsonb_build_object('name', 'Clinic ' || p_sub, 'contact_name', 'Dr. ' || p_sub, 'phone', p_phone),
    'form_data', jsonb_build_object('contact_name', 'Dr. ' || p_sub)))
$$;
grant execute on function tests.ingest(text, text) to service_role;

delete from whatsapp_automations where organization_id = '10000000-0000-0000-0000-000000000000';
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
do $$ declare r jsonb; begin
  r := tests.ingest('w-1', '98111 00010');
  perform tests.ok(r->>'message_id' is not null and r->>'message_skipped' is null
                   and (select template_id is null and content->'template'->>'name' = 'leadmate_welcome'
                          from whatsapp_messages where id = (r->>'message_id')::uuid),
                   '26. no automation row → legacy welcome, no error');
end $$;
reset role;
insert into whatsapp_automations (organization_id, trigger, enabled) values ('10000000-0000-0000-0000-000000000000', 'form_lead_created', true);
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
do $$ declare r jsonb; begin
  r := tests.ingest('w-2', '98111 00011');
  perform tests.ok((select template_id is null and content is not null and purpose = 'initial_outreach'
                      from whatsapp_messages where id = (r->>'message_id')::uuid), '17. automation without template → legacy row');
end $$;
reset role;
update whatsapp_automations set enabled = false where organization_id = '10000000-0000-0000-0000-000000000000';
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
do $$ declare r jsonb; begin
  r := tests.ingest('w-3', '98111 00012');
  perform tests.ok(r->>'message_id' is null, 'automation switched off → no legacy message either');
end $$;
reset role;

select tests.login('10000000-0000-0000-0000-00000000000a');
set role authenticated;
do $$ begin
  update whatsapp_automations set template_id = tests.tid('opd_offer'), variable_values = '{}', enabled = true;
  perform tests.ok((select variable_values = '{"price":"4,999"}' and created_by is null from whatsapp_automations),
                   'automation stores the complete values (default filled in)');
end $$;
reset role;
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
do $$ declare r jsonb; m whatsapp_messages; begin
  r := tests.ingest('w-4', '98111 00013');
  select * into m from whatsapp_messages where id = (r->>'message_id')::uuid;
  perform tests.ok(m.template_id = tests.tid('opd_offer') and m.variable_values = '{"price":"4,999"}' and m.content is null
                   and m.automation_id is not null and m.purpose = 'initial_outreach' and m.status = 'scheduled'
                   and m.user_id = '10000000-0000-0000-0000-00000000000c',
                   '16. new path: template_id + values, no content');
  perform tests.ok(m.scheduled_at <= now(), '16. first message due now, not in the sending window');
  r := tests.ingest('w-5', '+91 98111-00013');
  perform tests.ok(r->>'status' = 'duplicate' and r->>'message_id' is null and r->>'message_skipped' = 'already_queued',
                   '16. resubmission → no second message');
  r := render_whatsapp_message(m.id);
  perform tests.ok(r->'values'->>'teammate_name_auto' = 'Admin A', 'automation message renders (assigned admin)');
end $$;
reset role;

-- ---------------------------------------------------------------- campaigns (18–20)
select tests.login('10000000-0000-0000-0000-00000000000b');
set role authenticated;
do $$
declare r jsonb; c uuid;
begin
  r := queue_whatsapp_campaign(jsonb_build_object('template_id', tests.tid('spec_tpl'), 'variable_values', '{"note":"hi"}'::jsonb,
         'lead_ids', '["10000000-0000-0000-0000-0000000001a1","10000000-0000-0000-0000-0000000001a3","10000000-0000-0000-0000-0000000001a4"]'::jsonb,
         'dry_run', true));
  perform tests.ok(r->>'will_send' = '0' and r->'skipped' = '{"no_phone":1,"do_not_call":1,"missing_value":1}'
                   and not exists (select 1 from whatsapp_campaigns), '19. dry run counts skips and writes nothing');
  perform tests.throws($q$select queue_whatsapp_campaign(jsonb_build_object('name', 'x', 'template_id', tests.tid('spec_tpl'),
                          'variable_values', '{"note":"hi"}'::jsonb, 'lead_ids', '["10000000-0000-0000-0000-0000000001a4"]'::jsonb))$q$,
                       '22023', '19. nobody to message → refused');
  perform tests.throws($q$select queue_whatsapp_campaign(jsonb_build_object('name', 'x', 'template_id', tests.tid('opd_offer'),
                          'lead_ids', '["10000000-0000-0000-0000-0000000001a1","10000000-0000-0000-0000-0000000001a5"]'::jsonb))$q$,
                       '42501', '18. member cannot message another member''s lead');
  perform tests.throws($q$select queue_whatsapp_campaign(jsonb_build_object('name', 'x', 'template_id', tests.tid('pending_tpl'),
                          'lead_ids', '["10000000-0000-0000-0000-0000000001a1"]'::jsonb))$q$, '22023', 'campaign needs a sendable template');
  r := queue_whatsapp_campaign(jsonb_build_object('name', 'December offer', 'template_id', tests.tid('opd_offer'),
         'variable_values', '{}'::jsonb, 'lead_ids', '["10000000-0000-0000-0000-0000000001a1","10000000-0000-0000-0000-0000000001a2","10000000-0000-0000-0000-0000000001a1"]'::jsonb,
         'filters', '{"status":"new"}'::jsonb, 'send_mode', 'next_window'));
  c := (r->>'campaign_id')::uuid;
  perform tests.ok(r->>'will_send' = '2' and jsonb_array_length(r->'previews') = 2
                   and r->'previews'->0->>'text' like 'Hi! I''m Member M%', '20. campaign queued (duplicates removed), previews');
  perform tests.ok((select count(*) = 2 and bool_and(purpose = 'campaign' and status = 'scheduled' and content is null
                                                      and variable_values = '{"price":"4,999"}'
                                                      and user_id = '10000000-0000-0000-0000-00000000000b')
                      from whatsapp_messages where campaign_id = c), '20. one message per lead');
  perform tests.ok((select status from whatsapp_campaign_stats where campaign_id = c) = 'scheduled', '20. stats: scheduled');
end $$;
reset role;

select tests.login('10000000-0000-0000-0000-00000000000a');
set role authenticated;
do $$
declare r jsonb;
begin
  r := queue_whatsapp_campaign(jsonb_build_object('name', 'Admin one', 'template_id', tests.tid('opd_offer'),
         'lead_ids', '["10000000-0000-0000-0000-0000000001a5"]'::jsonb, 'send_mode', 'at_time', 'send_at', now() + interval '1 hour'));
  perform tests.ok(r->>'will_send' = '1' and (r->>'send_at')::timestamptz > now() + interval '59 minutes',
                   '18. admin may message any lead, at a chosen time');
  perform tests.throws($q$select queue_whatsapp_campaign(jsonb_build_object('name', 'x', 'template_id', tests.tid('opd_offer'),
                          'lead_ids', '["10000000-0000-0000-0000-0000000001a5"]'::jsonb, 'send_mode', 'at_time', 'send_at', now() + interval '100 days'))$q$,
                       '22023', 'send time limited to 90 days');
end $$;
reset role;

-- one message of the member's campaign is being sent; the admin's is delivered
update whatsapp_messages set status = 'pending'
 where id = (select id from whatsapp_messages where campaign_id = (select id from whatsapp_campaigns where name = 'December offer') limit 1);
update whatsapp_messages set status = 'sent', sent_at = now(), whatsapp_message_id = 'wamid.OUT1'
 where campaign_id = (select id from whatsapp_campaigns where name = 'Admin one');

select tests.login('10000000-0000-0000-0000-00000000000b');
set role authenticated;
do $$
declare c uuid := (select id from whatsapp_campaigns where name = 'December offer'); r jsonb;
begin
  perform tests.ok((select status from whatsapp_campaign_stats where campaign_id = c) = 'sending', '20. stats: sending');
  perform tests.ok((select status from whatsapp_campaign_stats s join whatsapp_campaigns w on w.id = s.campaign_id
                     where w.name = 'Admin one') = 'completed', '20. stats: completed');
  perform tests.throws($q$select cancel_whatsapp_campaign((select id from whatsapp_campaigns where name = 'Admin one'))$q$,
                       '42501', '20. only the creator or an admin cancels');
  r := cancel_whatsapp_campaign(c);
  perform tests.ok(r = '{"cancelled":1}'
                   and (select count(*) from whatsapp_messages where campaign_id = c and status = 'pending') = 1
                   and (select status from whatsapp_campaign_stats where campaign_id = c) = 'cancelled',
                   '20. cancel: scheduled cancelled, pending untouched');
end $$;
reset role;

-- ---------------------------------------------------------------- inbound (21–23, 27)
insert into tasks (organization_id, user_id, lead_id, type, title, due_date) values
  ('10000000-0000-0000-0000-000000000000', '10000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-0000000001a5',
   'reply_check', 'Check for a reply', current_date);
insert into whatsapp_messages (organization_id, lead_id, recipient_phone, message_type, content, status, scheduled_at)
values ('10000000-0000-0000-0000-000000000000', '10000000-0000-0000-0000-0000000001a2', '+919811100002', 'template',
        '{"template":{"name":"x"}}', 'scheduled', now() + interval '1 day');

select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
do $$
declare
  o  uuid := '10000000-0000-0000-0000-000000000000';
  l5 uuid := '10000000-0000-0000-0000-0000000001a5';
  l2 uuid := '10000000-0000-0000-0000-0000000001a2';
  n_events bigint := (select count(*) from whatsapp_webhook_events);
  n_inter  bigint := (select count(*) from interactions);
  r jsonb;
begin
  r := record_whatsapp_inbound(o, '{"wamid":"wamid.P1","from":"919999999999","timestamp":"2026-12-20T13:20:25Z","type":"text","text":"booking?"}');
  perform tests.ok(r = '{"result":"unmatched","lead_id":null}' and (select count(*) from whatsapp_webhook_events) = n_events
                   and (select count(*) from interactions) = n_inter, '21. unknown number: nothing stored');

  r := record_whatsapp_inbound(o, '{"wamid":"wamid.IN1","from":"919811100005","timestamp":"2026-12-20T13:20:25Z","type":"text","text":"Yes call me","button_payload":null,"context_wamid":"wamid.OUT1"}');
  perform tests.ok(r->>'result' = 'reply' and r->>'lead_id' = l5::text, '22. reply recognised');
  perform tests.ok((select replied_at = '2026-12-20T13:20:25Z' from whatsapp_messages where whatsapp_message_id = 'wamid.OUT1'),
                   '22. replied_at set on the answered message');
  perform tests.ok((select kind = 'whatsapp_reply' and summary = 'Yes call me' and user_id = '10000000-0000-0000-0000-00000000000c'
                           and data->>'message_id' is not null
                      from interactions where lead_id = l5 order by created_at desc limit 1), '22. reply logged by MedCortico Bot');
  perform tests.ok((select is_done and closed_reason = 'replied' from tasks where lead_id = l5 and type = 'reply_check'),
                   '22. reply check closed');
  perform tests.ok((select count(*) = 1 and bool_and(user_id = '10000000-0000-0000-0000-00000000000a' and not is_done
                                                    and title = 'WhatsApp reply from Admin Lead' and note = 'Yes call me')
                      from tasks where lead_id = l5 and type = 'whatsapp_reply'), '22. reply task for the assignee');
  r := record_whatsapp_inbound(o, '{"wamid":"wamid.IN2","from":"9811100005","timestamp":"2026-12-20T13:25:00Z","type":"image","text":null}');
  perform tests.ok((select count(*) = 1 and bool_and(note = E'Yes call me\n[image]')
                      from tasks where lead_id = l5 and type = 'whatsapp_reply'), '22. second reply appended to the same task');
  r := record_whatsapp_inbound(o, '{"wamid":"wamid.IN1","from":"919811100005","type":"text","text":"Yes call me"}');
  perform tests.ok(r->>'result' = 'duplicate', '22. same wamid → duplicate');

  r := record_whatsapp_inbound(o, '{"wamid":"wamid.IN3","from":"919811100002","timestamp":"2026-12-20T14:00:00Z","type":"text","text":" stop. "}');
  perform tests.ok(r->>'result' = 'opt_out', '23. "stop." → opt out');
  perform tests.ok((select status from leads where id = l2) = 'do-not-call'
                   and not exists (select 1 from whatsapp_messages where lead_id = l2 and status = 'scheduled')
                   and (select kind from interactions where lead_id = l2 order by created_at desc limit 1) = 'whatsapp_opt_out'
                   and not exists (select 1 from tasks where lead_id = l2 and type = 'whatsapp_reply'),
                   '23. lead Do not call, scheduled cancelled, logged, no task');
  perform tests.ok((select user_id from activity_log where entity_id = l2 and action = 'status_changed'
                     order by created_at desc limit 1) = '10000000-0000-0000-0000-00000000000c',
                   '27. STOP status change credited to the system user, not the lead''s creator');
  perform tests.throws($q$select record_whatsapp_inbound('10000000-0000-0000-0000-000000000000', '{"from":"91"}')$q$,
                       '22023', 'C3 needs wamid and from');
end $$;
reset role;

do $$ begin
  perform set_config('leadmate.actor', 'not-a-uuid', true);
  update leads set status = 'demo' where id = '10000000-0000-0000-0000-0000000001a5';
  perform tests.ok((select user_id from activity_log where entity_id = '10000000-0000-0000-0000-0000000001a5' and action = 'status_changed'
                     order by created_at desc limit 1) = '10000000-0000-0000-0000-00000000000a',
                   '27. a leadmate.actor that isn''t a user id falls back to the creator');
end $$;
select tests.login('10000000-0000-0000-0000-00000000000b');
set role authenticated;
do $$ begin
  update leads set status = 'follow-up' where id = '10000000-0000-0000-0000-0000000001a1';
  perform tests.ok((select user_id from activity_log where entity_id = '10000000-0000-0000-0000-0000000001a1' and action = 'status_changed'
                     order by created_at desc limit 1) = '10000000-0000-0000-0000-00000000000b',
                   '27. a signed-in member is still credited with their own change');
end $$;
reset role;

select set_config('request.jwt.claims', '{"role":"anon"}', false);
set role anon;
do $$ begin
  perform tests.throws('select * from whatsapp_templates', '42501', 'anon cannot read templates');
  perform tests.throws('select * from whatsapp_campaign_stats', '42501', 'anon cannot read campaign stats');
end $$;
reset role;

-- ---------------------------------------------------------------- for the setup-script check (25)
insert into organizations (id, name) values ('40000000-0000-0000-0000-000000000000', 'MedCortico');
insert into users (id, organization_id, email, full_name, role) values
  ('40000000-0000-0000-0000-00000000000a', '40000000-0000-0000-0000-000000000000', 'admin@mc.test', 'MC Admin', 'admin');

\echo 'WhatsApp SQL tests: all passed'
