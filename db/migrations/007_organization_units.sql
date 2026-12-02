CREATE FUNCTION hr.seed_administrator_permissions()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.role_code='administrator' THEN
    INSERT INTO hr.role_permission(company_id,role_code,permission) VALUES
      (NEW.company_id,NEW.role_code,'organization.read'),
      (NEW.company_id,NEW.role_code,'organization.manage')
    ON CONFLICT DO NOTHING;
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER seed_administrator_organization_permissions
AFTER INSERT ON hr.company_role
FOR EACH ROW EXECUTE FUNCTION hr.seed_administrator_permissions();

INSERT INTO hr.role_permission(company_id,role_code,permission)
  SELECT r.company_id,r.role_code,p.permission FROM hr.company_role r
  CROSS JOIN (VALUES('organization.read'),('organization.manage')) AS p(permission)
  WHERE r.role_code='administrator'
  ON CONFLICT DO NOTHING;

