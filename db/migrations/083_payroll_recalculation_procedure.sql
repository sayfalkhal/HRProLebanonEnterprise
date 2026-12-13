DROP POLICY payroll_run_line_recalculate_delete ON hr.payroll_run_line;
DROP POLICY payroll_run_issue_recalculate_delete ON hr.payroll_run_issue;
DROP POLICY payroll_run_income_tax_snapshot_recalculate_delete
  ON hr.payroll_run_income_tax_snapshot;

CREATE FUNCTION hr.delete_payroll_employee_calculation(
  p_company uuid,
  p_run uuid,
  p_employees uuid[]
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,hr
AS $$
DECLARE
  run_status text;
BEGIN
  IF NOT hr.can_access(p_company,'employee.manage')
     OR NOT hr.can_access(p_company,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'payroll recalculation is not authorized'
      USING ERRCODE='42501';
  END IF;
  IF p_employees IS NULL OR cardinality(p_employees) NOT BETWEEN 1 AND 100
     OR cardinality(p_employees) <> (
       SELECT count(DISTINCT employee_id) FROM unnest(p_employees) employee_id
     ) THEN
    RAISE EXCEPTION 'invalid payroll employee selection'
      USING ERRCODE='22023';
  END IF;

  SELECT status INTO run_status FROM hr.payroll_run
  WHERE company_id=p_company AND id=p_run FOR UPDATE;
  IF run_status NOT IN ('calculation','validation') THEN
    RAISE EXCEPTION 'payroll run cannot be recalculated in this state'
      USING ERRCODE='P0409';
  END IF;

  DELETE FROM hr.payroll_run_line
  WHERE company_id=p_company AND run_id=p_run
    AND employee_id=ANY(p_employees);
  DELETE FROM hr.payroll_run_issue
  WHERE company_id=p_company AND run_id=p_run
    AND (employee_id=ANY(p_employees) OR code='payroll_negative_net');
  DELETE FROM hr.payroll_run_income_tax_snapshot
  WHERE company_id=p_company AND run_id=p_run
    AND employee_id=ANY(p_employees);
END
$$;

REVOKE ALL ON FUNCTION
  hr.delete_payroll_employee_calculation(uuid,uuid,uuid[]) FROM PUBLIC;
