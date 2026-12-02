# Architecture decisions

## API and deployments
The local first development path is Flutter → Dart HTTP API → PostgreSQL. Serve over TLS in non-development deployments. The Windows service wrapper and service recovery remain to be implemented. Serverpod supports PostgreSQL and self-hosted Dart, but the initial Windows-only service can run using dart:io without Serverpod code generation or a Docker dependency. Re-evaluate after deployment and real-time requirements are benchmarked. Reference: https://docs.serverpod.dev/deployments/custom-hosting/hosting-elsewhere

## Company isolation
Begin with one cluster, explicit company IDs, transactional actor context, PostgreSQL row-level policies, and an application role without ownership or RLS bypass. Model company placement separately from its ID so dedicated databases can be evaluated before storing financial history or building cross-company reporting. This is an initial development decision. Per-company database routing, holding groups and group reporting are pending.

## Credentials and finance
Keep tokens in client memory initially and persist only digests on the host. During development, loopback HTTP is explicit. Before deployment, review password policies, durable throttling, session lifecycle, field permissions, TLS trust and operational secret storage. Financial engines will use fixed-point integer minor units, explicit rational conversion rules, and dated policy snapshots. Legal profiles and production payroll acceptance require verified official material and qualified local review.

## Device data
Use read-only attendance event feeds or authorized exports. Preserve source events and keep separate corrections. Protocol adapters and manufacturer-specific certification are pending.
