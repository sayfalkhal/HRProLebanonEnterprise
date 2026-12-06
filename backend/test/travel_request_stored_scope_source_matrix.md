# F43 manager stored-request-scope authorization matrix

**Contract:** approved travel scope in #224, implemented by #429 / migration 123. **Source base:** current B010@`04cbb3b379d408a64570ef82c3458a57016328c3`. This source-only matrix covers manager review queue, detail, decision, and RLS authorization. It excludes pending #224 self-service/branch-policy choices and #404 historic claim links. Tests are **NOT RUN**.

| Invariant | Required source evidence | Status |
|---|---|---|
| Review queue after branch transfer | Review queue requires `travel.review` and `employee.read_sensitive` at the requested branch, then filters pending rows and assigned reviewer steps to that same branch. | NOT RUN |
| Detail after branch transfer | Detail locks the request parent, checks sensitive-read plus an allowed travel permission using the request's stored branch, and completes those checks before reading revision, approval, or event rows. | NOT RUN |
| Versioned decision mutation after transfer | Mutation scope resolution reads the stored request branch and requires sensitive-read there before returning the operation scope or entering the write callback. Decision remains versioned and requires pending approval. | NOT RUN |
| Direct database read/update policy | Request SELECT and UPDATE RLS pair sensitive-read with travel permission at the immutable stored branch (including company scope when branch is NULL). | NOT RUN |
| Direct decision/event inserts | Decision and event INSERT policies bind the row to the matching request/employee and enforce actor plus travel review/manager and sensitive-read at the stored branch. | NOT RUN |

No product behavior is changed. No self-service or branch-discovery route is added. Tests, checks, builds, analysis, formatting, setup, and runtime were not run.
