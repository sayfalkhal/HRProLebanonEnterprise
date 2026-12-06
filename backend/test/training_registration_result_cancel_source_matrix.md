# F46 registration/result cancellation source matrix

Source review found that registration cancellation could leave an existing result attached to a cancelled enrollment. Result creation already requires a registered or confirmed registration, but the cancellation API and database state guard did not reject cancellation when a result was present, and existing result updates did not revalidate registration status.

Base pin: `batch/B010` at `78fe86f4ac6fa9d2334a7cea4208ebcd4e0218a4`.

| Invariant | Source evidence | Status |
| --- | --- | --- |
| API cancellation with an existing result | After employee and registration locks, API locks/authorizes the session and calls a permission-scoped boolean helper; an existing result returns a conflict before mutation. | NOT RUN |
| Direct SQL cancellation with an existing result | Additive migration143 trigger checks exact company/registration result existence and rejects the transition. Trigger name orders it after migration117, 130, and 142 registration guards. | NOT RUN |
| Cancellation without a result | Existing cancellation remains available in any session state when no result exists; capacity is released through the existing status count. | NOT RUN |
| Result mutation on cancelled registrations | API result scope checks the locked registration status. Migration143 also rejects direct result updates unless the locked registration remains registered or confirmed, covering preexisting inconsistent rows. | NOT RUN |
| Concurrent cancel/result create | API and direct result creation lock the registration before session; cancellation locks the same registration first. If a result commits first, cancellation sees and rejects it; if cancellation commits first, result creation sees a nonactive registration and rejects. | NOT RUN |
| Authorization and privilege | The existence helper returns only a boolean after employee-sensitive and company/branch enrollment checks; it is SECURITY DEFINER with fixed search_path and PUBLIC execute revoked. Trigger functions are SECURITY DEFINER and PUBLIC execute revoked. | NOT RUN |
| Migration boundary | Migration143 is additive; existing migrations remain unchanged. | NOT RUN |
| Execution gate | Source assertions only; tests/checks/build/analyze/format/setup remain NOT RUN. | NOT RUN |
