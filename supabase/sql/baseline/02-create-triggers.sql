-- LeadMate Database Schema - Triggers & Functions
-- Run this after 01-create-tables.sql

-- ============================================
-- FUNCTION: Update updated_at timestamp
-- ============================================
CREATE OR REPLACE FUNCTION update_updated_at_column()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Apply to tables with updated_at
CREATE TRIGGER update_organizations_updated_at 
  BEFORE UPDATE ON organizations
  FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_users_updated_at 
  BEFORE UPDATE ON users
  FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_leads_updated_at 
  BEFORE UPDATE ON leads
  FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_tasks_updated_at 
  BEFORE UPDATE ON tasks
  FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

-- ============================================
-- FUNCTION: Update last_interaction_at on leads
-- ============================================
CREATE OR REPLACE FUNCTION update_lead_last_interaction()
RETURNS TRIGGER AS $$
BEGIN
  UPDATE leads 
  SET last_interaction_at = NEW.created_at
  WHERE id = NEW.lead_id;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER update_lead_interaction_timestamp 
  AFTER INSERT ON interactions
  FOR EACH ROW EXECUTE FUNCTION update_lead_last_interaction();

-- ============================================
-- FUNCTION: Log activity on lead changes
-- ============================================
CREATE OR REPLACE FUNCTION log_lead_activity()
RETURNS TRIGGER AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO activity_log (
      organization_id, user_id, entity_type, entity_id, 
      action, description
    ) VALUES (
      NEW.organization_id, NEW.created_by, 'lead', NEW.id,
      'created', 'Created lead: ' || NEW.name
    );
  ELSIF TG_OP = 'UPDATE' AND OLD.status != NEW.status THEN
    INSERT INTO activity_log (
      organization_id, user_id, entity_type, entity_id,
      action, changes, description
    ) VALUES (
      NEW.organization_id, 
      COALESCE(current_setting('request.jwt.claims', true)::json->>'sub', NEW.created_by::text)::uuid,
      'lead', 
      NEW.id,
      'status_changed',
      jsonb_build_object(
        'field', 'status',
        'old_value', OLD.status,
        'new_value', NEW.status
      ),
      'Changed ' || NEW.name || ' status to ' || NEW.status
    );
  ELSIF TG_OP = 'UPDATE' AND OLD.assigned_to != NEW.assigned_to THEN
    INSERT INTO activity_log (
      organization_id, user_id, entity_type, entity_id,
      action, changes, description
    ) VALUES (
      NEW.organization_id,
      COALESCE(current_setting('request.jwt.claims', true)::json->>'sub', NEW.created_by::text)::uuid,
      'lead',
      NEW.id,
      'assigned',
      jsonb_build_object(
        'field', 'assigned_to',
        'old_value', OLD.assigned_to,
        'new_value', NEW.assigned_to
      ),
      'Reassigned ' || NEW.name
    );
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER log_lead_changes
  AFTER INSERT OR UPDATE ON leads
  FOR EACH ROW EXECUTE FUNCTION log_lead_activity();

-- ============================================
-- SUCCESS MESSAGE
-- ============================================
DO $$
BEGIN
  RAISE NOTICE 'Triggers and functions created successfully!';
  RAISE NOTICE 'Next: Run 03-create-views.sql';
END $$;
