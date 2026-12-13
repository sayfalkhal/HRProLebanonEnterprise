ALTER TABLE hr.membership
  ADD COLUMN role_version integer NOT NULL DEFAULT 1 CHECK (role_version > 0);

CREATE POLICY company_manager_membership_read ON hr.membership
  FOR SELECT USING (hr.can_access(company_id,'company.manage'));
CREATE POLICY company_manager_membership_role_version_update ON hr.membership
  FOR UPDATE USING (hr.can_access(company_id,'company.manage'))
  WITH CHECK (hr.can_access(company_id,'company.manage'));

CREATE POLICY company_manager_role_read ON hr.company_role
  FOR SELECT USING (hr.can_access(company_id,'company.manage'));
CREATE POLICY company_manager_role_permission_read ON hr.role_permission
  FOR SELECT USING (hr.can_access(company_id,'company.manage'));
CREATE POLICY company_manager_user_role_read ON hr.user_company_role
  FOR SELECT USING (hr.can_access(company_id,'company.manage'));
CREATE POLICY company_manager_user_role_insert ON hr.user_company_role
  FOR INSERT WITH CHECK (hr.can_access(company_id,'company.manage'));
CREATE POLICY company_manager_user_role_delete ON hr.user_company_role
  FOR DELETE USING (hr.can_access(company_id,'company.manage'));
