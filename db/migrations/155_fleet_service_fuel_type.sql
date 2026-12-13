-- Align the service-record type constraint with the frozen F47 API contract.
-- Keep migration116 immutable and preserve every existing accepted value.
ALTER TABLE hr.fleet_service_record
  ADD CONSTRAINT fleet_service_record_service_type_fuel_check
    CHECK (service_type IN ('maintenance','repair','inspection','fuel'));

ALTER TABLE hr.fleet_service_record
  DROP CONSTRAINT fleet_service_record_service_type_check;
