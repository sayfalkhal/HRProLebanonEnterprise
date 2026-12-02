CREATE FUNCTION hr.actor_id() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT nullif(current_setting('hr.actor_id', true), '')::uuid
$$;

ALTER TABLE hr.company ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.membership ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.permission_grant ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.audit_event ENABLE ROW LEVEL SECURITY;

CREATE POLICY own_memberships ON hr.membership
  FOR SELECT USING (user_id = hr.actor_id());

CREATE POLICY own_permissions ON hr.permission_grant
  FOR SELECT USING (user_id = hr.actor_id());

CREATE POLICY company_read ON hr.company
  FOR SELECT USING (archived_at IS NULL AND EXISTS (
    SELECT 1 FROM hr.permission_grant g
    WHERE g.company_id = company.id AND g.user_id = hr.actor_id() AND g.permission = 'company.read'
  ));

CREATE POLICY audit_append ON hr.audit_event FOR INSERT WITH CHECK (
  user_id IS NOT DISTINCT FROM hr.actor_id() AND
  (company_id IS NULL OR EXISTS (SELECT 1 FROM hr.membership m WHERE m.company_id = audit_event.company_id))
);

