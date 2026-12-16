-- LeadMate WhatsApp Integration - Table Creation
-- Run this after completing the initial setup (01-05)

-- ============================================
-- 1. WHATSAPP_MESSAGES TABLE
-- Tracks all outgoing WhatsApp messages and their lifecycle
-- ============================================
CREATE TABLE whatsapp_messages (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id UUID NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  lead_id UUID NOT NULL REFERENCES leads(id) ON DELETE CASCADE,
  user_id UUID REFERENCES users(id) ON DELETE SET NULL,
  interaction_id UUID REFERENCES interactions(id) ON DELETE SET NULL,
  
  -- Message identification from WhatsApp
  whatsapp_message_id TEXT,
  recipient_phone TEXT NOT NULL,
  
  -- Message content/type
  message_type TEXT NOT NULL DEFAULT 'text',
  template_name TEXT,
  content JSONB,
  
  -- Scheduling
  scheduled_at TIMESTAMPTZ,
  
  -- Status tracking
  status TEXT NOT NULL DEFAULT 'scheduled',
  
  -- WhatsApp conversation data from webhook
  conversation_id TEXT,
  conversation_category TEXT,
  pricing_info JSONB,
  
  -- Error tracking
  error_code INTEGER,
  error_message TEXT,
  error_details JSONB,
  
  -- Retry logic
  retry_count INTEGER NOT NULL DEFAULT 0,
  max_retries INTEGER NOT NULL DEFAULT 3,
  next_retry_at TIMESTAMPTZ,
  
  -- Timestamps
  sent_at TIMESTAMPTZ,
  delivered_at TIMESTAMPTZ,
  read_at TIMESTAMPTZ,
  failed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Indexes for performance
CREATE INDEX idx_whatsapp_messages_lead ON whatsapp_messages(lead_id);
CREATE INDEX idx_whatsapp_messages_org ON whatsapp_messages(organization_id);
CREATE INDEX idx_whatsapp_messages_status ON whatsapp_messages(status);
CREATE INDEX idx_whatsapp_messages_wamid ON whatsapp_messages(whatsapp_message_id) WHERE whatsapp_message_id IS NOT NULL;
CREATE INDEX idx_whatsapp_messages_retry ON whatsapp_messages(next_retry_at) 
  WHERE status = 'failed' AND retry_count < max_retries;
CREATE INDEX idx_whatsapp_messages_scheduled ON whatsapp_messages(scheduled_at) 
  WHERE status = 'scheduled';
CREATE INDEX idx_whatsapp_messages_created ON whatsapp_messages(created_at DESC);

-- ============================================
-- 2. WHATSAPP_WEBHOOK_EVENTS TABLE
-- Raw webhook event log for debugging, audit, and replay
-- ============================================
CREATE TABLE whatsapp_webhook_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id UUID REFERENCES organizations(id) ON DELETE CASCADE,
  
  -- Event identification
  event_type TEXT NOT NULL,
  whatsapp_message_id TEXT,
  recipient_phone TEXT,
  
  -- Raw webhook payload
  payload JSONB NOT NULL,
  
  -- Processing status
  processed BOOLEAN NOT NULL DEFAULT false,
  processed_at TIMESTAMPTZ,
  processing_error TEXT,
  
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Indexes for webhook processing
CREATE INDEX idx_webhook_events_unprocessed ON whatsapp_webhook_events(created_at) 
  WHERE processed = false;
CREATE INDEX idx_webhook_events_wamid ON whatsapp_webhook_events(whatsapp_message_id) 
  WHERE whatsapp_message_id IS NOT NULL;
CREATE INDEX idx_webhook_events_org ON whatsapp_webhook_events(organization_id);
CREATE INDEX idx_webhook_events_created ON whatsapp_webhook_events(created_at DESC);

-- ============================================
-- 3. ADD COLUMNS TO LEADS TABLE
-- Lead-level message tracking for quick queries
-- ============================================
ALTER TABLE leads ADD COLUMN last_message_sent_at TIMESTAMPTZ;
ALTER TABLE leads ADD COLUMN last_message_delivered_at TIMESTAMPTZ;
ALTER TABLE leads ADD COLUMN last_message_read_at TIMESTAMPTZ;
ALTER TABLE leads ADD COLUMN total_messages_sent INTEGER NOT NULL DEFAULT 0;
ALTER TABLE leads ADD COLUMN total_messages_failed INTEGER NOT NULL DEFAULT 0;

-- Index for message tracking queries
CREATE INDEX idx_leads_last_message_sent ON leads(last_message_sent_at DESC);

-- ============================================
-- 4. WHATSAPP_SEND_PREFERENCES TABLE
-- Organization-specific sending time preferences
-- ============================================
CREATE TABLE whatsapp_send_preferences (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id UUID NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  
  -- Optimal sending window (in organization's timezone)
  preferred_start_hour INTEGER NOT NULL DEFAULT 18, -- 6 PM
  preferred_end_hour INTEGER NOT NULL DEFAULT 20,   -- 8 PM
  timezone TEXT NOT NULL DEFAULT 'UTC',
  
  -- Days of week to send (0 = Sunday, 6 = Saturday)
  -- NULL means all days allowed
  allowed_days INTEGER[],
  
  -- Rate limiting
  max_messages_per_hour INTEGER,
  max_messages_per_day INTEGER,
  
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  
  CONSTRAINT check_hours CHECK (
    preferred_start_hour >= 0 AND preferred_start_hour <= 23 AND
    preferred_end_hour >= 0 AND preferred_end_hour <= 23 AND
    preferred_start_hour < preferred_end_hour
  )
);

CREATE UNIQUE INDEX idx_send_prefs_org ON whatsapp_send_preferences(organization_id);

-- ============================================
-- CONSTRAINTS & VALIDATIONS
-- ============================================

-- Valid message statuses
ALTER TABLE whatsapp_messages ADD CONSTRAINT check_message_status 
  CHECK (status IN ('scheduled', 'pending', 'sent', 'delivered', 'read', 'failed', 'deleted', 'cancelled'));

-- Valid message types
ALTER TABLE whatsapp_messages ADD CONSTRAINT check_message_type 
  CHECK (message_type IN ('text', 'template', 'image', 'video', 'document', 'audio', 'location'));

-- Valid event types
ALTER TABLE whatsapp_webhook_events ADD CONSTRAINT check_event_type 
  CHECK (event_type IN ('status', 'message', 'template_update', 'system'));

-- Retry count cannot exceed max retries
ALTER TABLE whatsapp_messages ADD CONSTRAINT check_retry_limit 
  CHECK (retry_count <= max_retries);

-- ============================================
-- SUCCESS MESSAGE
-- ============================================
DO $$
BEGIN
  RAISE NOTICE 'WhatsApp tables created successfully!';
  RAISE NOTICE 'Next: Run 07-whatsapp-triggers.sql';
END $$;
