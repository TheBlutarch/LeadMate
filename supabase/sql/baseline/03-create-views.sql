-- LeadMate Database Schema - Views
-- Run this after 02-create-triggers.sql

-- ============================================
-- VIEW: User Task Summary
-- Quick summary of each user's workload
-- ============================================
CREATE VIEW user_task_summary AS
SELECT 
  u.id as user_id,
  u.full_name,
  u.organization_id,
  COUNT(DISTINCT l.id) FILTER (WHERE l.status = 'active') as active_leads,
  COUNT(DISTINCT l.id) FILTER (WHERE l.status = 'converted') as converted_leads,
  COUNT(t.id) FILTER (WHERE t.is_done = false AND t.due_date <= CURRENT_DATE) as due_tasks,
  COUNT(t.id) FILTER (WHERE t.is_done = false AND t.due_date < CURRENT_DATE) as overdue_tasks
FROM users u
LEFT JOIN leads l ON l.assigned_to = u.id
LEFT JOIN tasks t ON t.user_id = u.id
WHERE u.is_active = true
GROUP BY u.id, u.full_name, u.organization_id;

-- ============================================
-- VIEW: Daily Task View
-- Pre-filtered view for "tasks due today"
-- ============================================
CREATE VIEW daily_task_view AS
SELECT 
  t.*,
  l.name as lead_name,
  l.contact as lead_contact,
  l.status as lead_status,
  u.full_name as assigned_user
FROM tasks t
LEFT JOIN leads l ON t.lead_id = l.id
LEFT JOIN users u ON t.user_id = u.id
WHERE t.is_done = false 
  AND t.due_date <= CURRENT_DATE
  AND (l.status IS NULL OR l.status = 'active');

-- ============================================
-- SUCCESS MESSAGE
-- ============================================
DO $$
BEGIN
  RAISE NOTICE 'Views created successfully!';
  RAISE NOTICE 'Next: Run 04-enable-rls.sql';
END $$;
