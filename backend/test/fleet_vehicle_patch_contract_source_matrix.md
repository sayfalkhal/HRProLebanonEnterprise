# F47 vehicle PATCH contract source matrix

- Source base: `batch/B010@7f37b75374109a00f94390910a5fbb0d9f10ce07`.
- Route source: `fleet_request.dart` PATCH allowlist rejects `branch_id` and maps only the frozen mutable vehicle fields.
- Data source: `Fleet.updateVehicle` resolves authorization from the vehicle's stored scope, requires `fleet.manage`, uses the expected version, and never mutates `branch_id`.
- Database source: migration 116 rejects direct updates that change company or branch identity.
- The route, data-layer scope, and trigger are source-covered; tests are written and **NOT RUN** under the owner-approved TestGate.
