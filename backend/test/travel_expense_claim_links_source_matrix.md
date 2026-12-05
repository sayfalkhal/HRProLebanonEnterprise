# F43 travel-to-expense-claim link source matrix

This matrix describes source assertions only. **No tests or checks have run.**

| Contract area | Source regression |
|---|---|
| Read scope and privacy | Branch `travel.read` plus claim read and employee sensitive access can read only the exact scoped trip links. Missing sensitive access, another branch, or another company receives generic 403 without link/claim metadata. The response includes version and status snapshots only; it exposes no claim amount, currency, purpose, receipt, or payment fields. |
| Link creation | POST supplies exactly `claim_id` and `claim_version`, with `If-Match` carrying `travel_version` and an `x-operation-id`. The response is the minimal `{link:{id,travel_request_id,claim_id,claim_version,travel_version}}` envelope. Company, employee, branch, trip, claim status, and current revision are revalidated under locks. |
| One-to-many and idempotency | Two distinct draft claims for the same employee/trip can be linked; same actor/body/op replays the same receipt. A stale travel version conflicts with no new link/event/receipt. Revoking employee sensitive-read access before receipt replay denies with no response disclosure. A wrong-company or post-transfer branch mismatch is denied without writes. After employee transfer, an otherwise approved trip with linked claims reports `can_link:false`; stale linked records remain readable to authorized company scope. #419 resolves this with the current employee-claim snapshot branch guard. |
| Append-only history | Each link creates exactly one `linked` event with matching actor, operation, travel/claim versions and revisions. Claim and travel lifecycle events append to every link. Link/event UPDATE and DELETE are rejected; the route has no delete action. |
| Review-required transitions | An approved same-branch amendment records `travel_amendment_approved` with `review_required=false`. After a synthetic employee branch transfer, an approved amendment records `travel_amendment_review_required`; cancellation records `travel_cancelled_review_required`. Links remain present, preserve the original approved-travel revision, and report review required. |
| Corrected claim eligibility and transfer lock | A linked claim is submitted and approved in its original branch, then the synthetic employee is transferred. Correcting the approved claim is denied generically; revision, claim/link events, audit, and operation receipt remain unchanged. Migration122 locks the current employee row `FOR SHARE` before the travel row and holds both through the link-event trigger transaction, so a concurrent transfer cannot commit between branch validation and event append. | API no-write regression in `api_integration_test.dart`; lock-order source assertion in `travel_expense_claim_links_source_test.dart`; depends on W4 #419 `a090a27`. NOT RUN. |
| Sensitive revision projection (#408) | Authorized detail returns draft and submission revisions in ascending revision order with the exact frozen revision fields. The estimate remains decimal text (`502.75`); company/request/employee path scope is respected, and revision rows contain no actual-cost or payment fields. A different branch receives generic 403 without revision payload. | Depends on W1 #408 revision projection; source-only assertion in `api_integration_test.dart`; NOT RUN. |
| Non-financial association | Link/list/event schemas and API envelopes carry identifiers and lifecycle versions only. The flow creates no payment or expense transaction. |

The source case is in `api_integration_test.dart` and is based on the integrated
dispatcher stack #420 at `3cddaf9ff854ea55057f5f49b3fd5c5f7ba71046`, which
includes W1 #419 and routes both travel requests and claim links through `Api`.
The corrected-claim branch-transfer case additionally depends on W4's #419
follow-up at `a090a2739f84dedb6493e3cab102c43bac53585d` for the employee-row
lock and corrected-event eligibility recheck.
The sensitive revision projection assertion additionally depends on W1 #408.
All assertions remain **NOT RUN**.
