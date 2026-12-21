-- Test 25: supabase/sql/tools/setup_form_intake.sql, run twice by run.sh after
-- migration 10, for the org "MedCortico" created at the end of 11_whatsapp_tests.sql.

\set ON_ERROR_STOP 1
set client_min_messages = notice;

do $$
declare o uuid := '40000000-0000-0000-0000-000000000000';
begin
  perform tests.ok((select count(*) from intake_settings where organization_id = o) = 1
                   and (select follow_up_days from intake_settings where organization_id = o) = 1,
                   '25. intake settings created once');
  perform tests.ok((select count(*) from users where organization_id = o and is_system and full_name = 'MedCortico Bot') = 1,
                   '25. one system user, named MedCortico Bot');
  perform tests.ok((select count(*) from whatsapp_automations
                     where organization_id = o and trigger = 'form_lead_created' and template_id is null and enabled
                       and created_by = '40000000-0000-0000-0000-00000000000a') = 1,
                   '25. one empty first-message rule, created by the first admin');
end $$;

\echo 'Setup script checks: all passed'
