-- LeadMate WhatsApp Integration - Row Level Security (RLS)
-- Run this after 07-whatsapp-triggers.sql

-- ============================================
-- ENABLE RLS ON WHATSAPP TABLES
-- ============================================
ALTER TABLE whatsapp_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE whatsapp_webhook_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE whatsapp_send_preferences ENABLE ROW LEVEL SECURITY;

-- ============================================
-- WHATSAPP_MESSAGES POLICIES
-- ============================================

-- Users can view messages for leads in their organization
CREATE POLICY "Users can view org whatsapp messages"
  ON whatsapp_messages FOR SELECT
  USING (
    organization_id IN (
      SELECT organization_id FROM users WHERE id = auth.uid()
    )
  );

-- Users and service role can create messages
CREATE POLICY "Users and service can create whatsapp messages"
  ON whatsapp_messages FOR INSERT
  WITH CHECK (
    organization_id IN (
      SELECT organization_id FROM users WHERE id = auth.uid()
    )
    OR auth.jwt() ->> 'role' = 'service_role'
  );

-- Users and service role can update messages
-- Backend needs this for webhook processing and retry logic
CREATE POLICY "Users and service can update whatsapp messages"
  ON whatsapp_messages FOR UPDATE
  USING (
    organization_id IN (
      SELECT organization_id FROM users WHERE id = auth.uid()
    )
    OR auth.jwt() ->> 'role' = 'service_role'
  );

-- Admins can delete messages in their organization
CREATE POLICY "Admins can delete org whatsapp messages"
  ON whatsapp_messages FOR DELETE
  USING (
    organization_id IN (
      SELECT organization_id FROM users 
      WHERE id = auth.uid() AND role = 'admin'
    )
  );

-- ============================================
-- WHATSAPP_WEBHOOK_EVENTS POLICIES
-- ============================================

-- Service role can view webhook events (for backend processing)
-- Users with valid JWT can also view their org's events
CREATE POLICY "Service and users can view webhook events"
  ON whatsapp_webhook_events FOR SELECT
  USING (
    organization_id IN (
      SELECT organization_id FROM users WHERE id = auth.uid()
    )
    OR auth.jwt() ->> 'role' = 'service_role'
  );

-- Service role can insert webhook events (backend receives webhooks)
CREATE POLICY "Service can insert webhook events"
  ON whatsapp_webhook_events FOR INSERT
  WITH CHECK (true);

-- Service role can update webhook processing status
CREATE POLICY "Service can update webhook events"
  ON whatsapp_webhook_events FOR UPDATE
  USING (true);

-- Admins can delete webhook events (for cleanup)
CREATE POLICY "Admins can delete org webhook events"
  ON whatsapp_webhook_events FOR DELETE
  USING (
    organization_id IN (
      SELECT organization_id FROM users 
      WHERE id = auth.uid() AND role = 'admin'
    )
  );

-- ============================================
-- WHATSAPP_SEND_PREFERENCES POLICIES
-- ============================================

-- Users can view their organization's send preferences
CREATE POLICY "Users can view org send preferences"
  ON whatsapp_send_preferences FOR SELECT
  USING (
    organization_id IN (
      SELECT organization_id FROM users WHERE id = auth.uid()
    )
  );

-- Admins can manage send preferences for their organization
CREATE POLICY "Admins can manage org send preferences"
  ON whatsapp_send_preferences FOR ALL
  USING (
    organization_id IN (
      SELECT organization_id FROM users 
      WHERE id = auth.uid() AND role = 'admin'
    )
  );

-- ============================================
-- SUCCESS MESSAGE
-- ============================================
DO $$
BEGIN
  RAISE NOTICE 'WhatsApp RLS policies created successfully!';
  RAISE NOTICE 'WhatsApp integration database setup complete!';
  RAISE NOTICE '';
  RAISE NOTICE 'You can now:';
  RAISE NOTICE '1. Send WhatsApp messages via your BSP API';
  RAISE NOTICE '2. Process webhook callbacks to update message status';
  RAISE NOTICE '3. Query message history and retry failed messages';
END $$;
