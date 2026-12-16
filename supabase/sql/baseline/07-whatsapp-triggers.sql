-- LeadMate WhatsApp Integration - Triggers & Functions
-- Run this after 06-whatsapp-tables.sql

-- ============================================
-- FUNCTION: Update updated_at timestamp for whatsapp_messages
-- ============================================
CREATE TRIGGER update_whatsapp_messages_updated_at 
  BEFORE UPDATE ON whatsapp_messages
  FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

-- Apply to send preferences table
CREATE TRIGGER update_whatsapp_send_preferences_updated_at 
  BEFORE UPDATE ON whatsapp_send_preferences
  FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

-- ============================================
-- FUNCTION: Calculate next optimal send time for organization
-- ============================================
CREATE OR REPLACE FUNCTION get_next_optimal_send_time(
  p_organization_id UUID,
  p_base_time TIMESTAMPTZ DEFAULT now()
)
RETURNS TIMESTAMPTZ AS $$
DECLARE
  v_prefs RECORD;
  v_target_time TIMESTAMPTZ;
  v_day_of_week INTEGER;
  v_days_to_add INTEGER := 0;
BEGIN
  -- Get organization preferences (or use defaults)
  SELECT 
    COALESCE(preferred_start_hour, 18) as start_hour,
    COALESCE(preferred_end_hour, 20) as end_hour,
    COALESCE(timezone, 'UTC') as tz,
    allowed_days
  INTO v_prefs
  FROM whatsapp_send_preferences
  WHERE organization_id = p_organization_id;
  
  -- If no preferences found, use defaults
  IF NOT FOUND THEN
    v_prefs.start_hour := 18;
    v_prefs.end_hour := 20;
    v_prefs.tz := 'UTC';
    v_prefs.allowed_days := NULL;
  END IF;
  
  -- Calculate target time (start of sending window today)
  v_target_time := date_trunc('day', p_base_time) + 
                   (v_prefs.start_hour || ' hours')::INTERVAL;
  
  -- If we're already past the end of today's window, move to tomorrow
  IF p_base_time > (date_trunc('day', p_base_time) + (v_prefs.end_hour || ' hours')::INTERVAL) THEN
    v_target_time := v_target_time + INTERVAL '1 day';
  END IF;
  
  -- Check allowed days if specified
  IF v_prefs.allowed_days IS NOT NULL THEN
    v_day_of_week := EXTRACT(DOW FROM v_target_time)::INTEGER;
    
    -- Keep adding days until we hit an allowed day (max 7 iterations)
    WHILE NOT (v_day_of_week = ANY(v_prefs.allowed_days)) AND v_days_to_add < 7 LOOP
      v_target_time := v_target_time + INTERVAL '1 day';
      v_day_of_week := EXTRACT(DOW FROM v_target_time)::INTEGER;
      v_days_to_add := v_days_to_add + 1;
    END LOOP;
  END IF;
  
  RETURN v_target_time;
END;
$$ LANGUAGE plpgsql;

-- ============================================
-- FUNCTION: Update lead message tracking
-- ============================================
CREATE OR REPLACE FUNCTION update_lead_message_stats()
RETURNS TRIGGER AS $$
BEGIN
  -- Update last_message_sent_at when status changes to 'sent'
  IF NEW.status = 'sent' AND (OLD.status IS NULL OR OLD.status != 'sent') THEN
    UPDATE leads 
    SET 
      last_message_sent_at = NEW.sent_at,
      total_messages_sent = total_messages_sent + 1
    WHERE id = NEW.lead_id;
  END IF;
  
  -- Update last_message_delivered_at when status changes to 'delivered'
  IF NEW.status = 'delivered' AND (OLD.status IS NULL OR OLD.status != 'delivered') THEN
    UPDATE leads 
    SET last_message_delivered_at = NEW.delivered_at
    WHERE id = NEW.lead_id;
  END IF;
  
  -- Update last_message_read_at when status changes to 'read'
  IF NEW.status = 'read' AND (OLD.status IS NULL OR OLD.status != 'read') THEN
    UPDATE leads 
    SET last_message_read_at = NEW.read_at
    WHERE id = NEW.lead_id;
  END IF;
  
  -- Update total_messages_failed when status changes to 'failed'
  IF NEW.status = 'failed' AND (OLD.status IS NULL OR OLD.status != 'failed') THEN
    UPDATE leads 
    SET total_messages_failed = total_messages_failed + 1
    WHERE id = NEW.lead_id;
  END IF;
  
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER update_lead_message_tracking 
  AFTER INSERT OR UPDATE OF status ON whatsapp_messages
  FOR EACH ROW EXECUTE FUNCTION update_lead_message_stats();

-- ============================================
-- FUNCTION: Log WhatsApp message activity
-- ============================================
CREATE OR REPLACE FUNCTION log_whatsapp_message_activity()
RETURNS TRIGGER AS $$
DECLARE
  v_lead_name TEXT;
  v_user_id UUID;
BEGIN
  -- Get lead name and user_id for activity log
  SELECT name INTO v_lead_name FROM leads WHERE id = NEW.lead_id;
  v_user_id := COALESCE(
    NEW.user_id,
    COALESCE(
      (current_setting('request.jwt.claims', true)::json->>'sub')::uuid,
      NULL
    )
  );
  
  -- Log message sent
  IF TG_OP = 'INSERT' THEN
    INSERT INTO activity_log (
      organization_id, user_id, entity_type, entity_id,
      action, description
    ) VALUES (
      NEW.organization_id,
      v_user_id,
      'whatsapp_message',
      NEW.id,
      'message_created',
      'WhatsApp message queued for ' || v_lead_name
    );
  
  -- Log status changes
  ELSIF TG_OP = 'UPDATE' AND OLD.status != NEW.status THEN
    INSERT INTO activity_log (
      organization_id, user_id, entity_type, entity_id,
      action, changes, description
    ) VALUES (
      NEW.organization_id,
      v_user_id,
      'whatsapp_message',
      NEW.id,
      'status_changed',
      jsonb_build_object(
        'field', 'status',
        'old_value', OLD.status,
        'new_value', NEW.status,
        'lead_name', v_lead_name
      ),
      'WhatsApp message ' || NEW.status || ' for ' || v_lead_name
    );
    
    -- Log failed messages with error details
    IF NEW.status = 'failed' THEN
      INSERT INTO activity_log (
        organization_id, user_id, entity_type, entity_id,
        action, changes, description
      ) VALUES (
        NEW.organization_id,
        v_user_id,
        'whatsapp_message',
        NEW.id,
        'message_failed',
        jsonb_build_object(
          'error_code', NEW.error_code,
          'error_message', NEW.error_message,
          'retry_count', NEW.retry_count,
          'lead_name', v_lead_name
        ),
        'WhatsApp message failed for ' || v_lead_name || 
        CASE 
          WHEN NEW.error_message IS NOT NULL THEN ': ' || NEW.error_message 
          ELSE '' 
        END
      );
    END IF;
  END IF;
  
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER log_whatsapp_message_changes
  AFTER INSERT OR UPDATE OF status ON whatsapp_messages
  FOR EACH ROW EXECUTE FUNCTION log_whatsapp_message_activity();

-- ============================================
-- FUNCTION: Calculate next retry time with relaxed intervals
-- Schedules retries for optimal sending time (6-8 PM)
-- ============================================
CREATE OR REPLACE FUNCTION calculate_next_retry()
RETURNS TRIGGER AS $$
DECLARE
  v_retry_time TIMESTAMPTZ;
BEGIN
  -- Only calculate if message failed and hasn't exceeded retry limit
  IF NEW.status = 'failed' AND NEW.retry_count < NEW.max_retries THEN
    
    -- Calculate base retry time
    -- Retry 0 → 30 minutes, Retry 1 → 2 hours, Retry 2+ → next day optimal window
    CASE NEW.retry_count
      WHEN 0 THEN
        v_retry_time := now() + INTERVAL '30 minutes';
      WHEN 1 THEN
        v_retry_time := now() + INTERVAL '2 hours';
      ELSE
        -- For retry 2+, schedule for next day's optimal window
        v_retry_time := get_next_optimal_send_time(
          NEW.organization_id,
          now() + INTERVAL '1 day'
        );
    END CASE;
    
    NEW.next_retry_at := v_retry_time;
    
    -- Don't retry error 131047 (24-hour window expired)
    IF NEW.error_code = 131047 THEN
      NEW.next_retry_at := NULL;
      NEW.retry_count := NEW.max_retries; -- Mark as max retries to prevent retry
    END IF;
  ELSE
    NEW.next_retry_at := NULL;
  END IF;
  
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER calculate_whatsapp_retry_time
  BEFORE UPDATE OF status ON whatsapp_messages
  FOR EACH ROW 
  WHEN (NEW.status = 'failed')
  EXECUTE FUNCTION calculate_next_retry();

-- ============================================
-- SUCCESS MESSAGE
-- ============================================
DO $$
BEGIN
  RAISE NOTICE 'WhatsApp triggers and functions created successfully!';
  RAISE NOTICE 'Next: Run 08-whatsapp-rls.sql';
END $$;
