# F47 vehicle PATCH contract source matrix

- Source base: `batch/B010@1ff6e94cb852391416a0f40d58de7dc2c4e1e5f2`.
- Route source: `fleet_request.dart` PATCH allowlist rejects `branch_id` and maps only the frozen mutable vehicle fields.
- Data source: `Fleet.updateVehicle` resolves authorization from the vehicle's stored scope, requires `fleet.manage`, uses the expected version, and never mutates `branch_id`.
- Database source: migration 116 rejects direct updates that change company or branch identity.
- The route, data-layer scope, and trigger are source-covered; tests are written and **NOT RUN** under the owner-approved TestGate.
