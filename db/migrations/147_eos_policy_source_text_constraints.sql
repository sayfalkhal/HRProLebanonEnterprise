-- Keep direct database writes within the same text contract as the API.
-- NOT VALID preserves any historical metadata while enforcing new writes.
ALTER TABLE hr.employee_eos_policy_source_version
  ADD CONSTRAINT employee_eos_policy_source_title_no_controls
    CHECK (source_title !~ '[[:cntrl:]]') NOT VALID,
  ADD CONSTRAINT employee_eos_policy_jurisdiction_no_controls
    CHECK (jurisdiction_reference !~ '[[:cntrl:]]') NOT VALID;
