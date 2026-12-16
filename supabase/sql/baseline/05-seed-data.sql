-- LeadMate Database Schema - Seed Data (Optional)
-- Run this after 04-enable-rls.sql
-- This creates test data for development

-- WARNING: This creates an organization with a test admin user
-- You'll need to replace the user ID with your actual Google auth user ID

-- ============================================
-- 1. CREATE TEST ORGANIZATION
-- ============================================
INSERT INTO organizations (id, name, business_context)
VALUES (
  '00000000-0000-0000-0000-000000000001',
  'Demo Startup',
  'We help clinics and health businesses save time and grow with ReceptionMate, Content Mate, ClinicMate, and Online OPD.'
);

-- ============================================
-- 2. CREATE TEST ADMIN USER
-- ============================================
-- IMPORTANT: Replace this ID with your actual Supabase Auth user ID
-- Get it from: Supabase Dashboard → Authentication → Users
-- Or use: SELECT auth.uid() after signing in

INSERT INTO users (id, organization_id, email, full_name, role, google_id)
VALUES (
  '00000000-0000-0000-0000-000000000002', -- Replace with your auth.uid()
  '00000000-0000-0000-0000-000000000001',
  'admin@example.com', -- Replace with your email
  'Admin User', -- Replace with your name
  'admin',
  'google-id-placeholder' -- Replace with your Google ID
);

-- ============================================
-- 3. CREATE SAMPLE LEADS
-- ============================================
INSERT INTO leads (id, organization_id, assigned_to, created_by, name, contact, interest, memory, status)
VALUES
  (
    '00000000-0000-0000-0000-000000000101',
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000002',
    'Dr. Aisha Mehta',
    '+91 98765 43210',
    'ClinicMate',
    'Busy expanding her dermatology clinic. Likes concise practical demonstrations.',
    'active'
  ),
  (
    '00000000-0000-0000-0000-000000000102',
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000002',
    'Rohan Kapoor',
    'rohan@healthplus.in',
    'Content Mate',
    'Wants patient-education reels. Needs partner approval.',
    'active'
  ),
  (
    '00000000-0000-0000-0000-000000000103',
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000002',
    'Dr. Neel Shah',
    'neel@careplus.in',
    'Online OPD',
    'Converted after walkthrough. Check in quarterly.',
    'converted'
  );

-- ============================================
-- 4. CREATE SAMPLE INTERACTIONS
-- ============================================
INSERT INTO interactions (lead_id, user_id, organization_id, kind, summary, interaction_date)
VALUES
  (
    '00000000-0000-0000-0000-000000000101',
    '00000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000001',
    'sales_conversation',
    'Asked how ClinicMate could reduce receptionist workload.',
    CURRENT_DATE - INTERVAL '9 days'
  ),
  (
    '00000000-0000-0000-0000-000000000101',
    '00000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000001',
    'greeting',
    'Said she is in the middle of clinic expansion and asked for a short follow-up.',
    CURRENT_DATE - INTERVAL '3 days'
  ),
  (
    '00000000-0000-0000-0000-000000000102',
    '00000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000001',
    'sales_conversation',
    'Liked the content plan and requested examples.',
    CURRENT_DATE - INTERVAL '7 days'
  );

-- ============================================
-- 5. CREATE SAMPLE TASKS
-- ============================================
INSERT INTO tasks (organization_id, user_id, lead_id, type, title, due_date, ai_guidance)
VALUES
  (
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000101',
    'call',
    'Call Dr. Aisha Mehta',
    CURRENT_DATE,
    '{"pre_call_brief": "Aisha is expanding her dermatology clinic and previously asked about reducing front-desk workload.", "call_goal": "Agree a 15-minute practical ClinicMate demo."}'::jsonb
  ),
  (
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000102',
    'text',
    'Text Rohan Kapoor',
    CURRENT_DATE,
    '{"exact_message": "Hi Rohan — sharing a quick thought on the patient-education reels we discussed. Would it help if I sent 3 sample reel ideas for you and your partner to review?"}'::jsonb
  ),
  (
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000002',
    NULL,
    'general',
    'Review this week''s demo bookings',
    CURRENT_DATE,
    NULL
  );

-- ============================================
-- SUCCESS MESSAGE
-- ============================================
DO $$
BEGIN
  RAISE NOTICE 'Seed data created successfully!';
  RAISE NOTICE '';
  RAISE NOTICE 'IMPORTANT: Update the user ID in this script with your actual Supabase Auth user ID';
  RAISE NOTICE 'Get it from: Supabase Dashboard → Authentication → Users';
  RAISE NOTICE '';
  RAISE NOTICE 'Organization ID: 00000000-0000-0000-0000-000000000001';
  RAISE NOTICE 'Test leads: 3 created';
  RAISE NOTICE 'Test tasks: 3 created (2 lead tasks, 1 personal)';
END $$;
