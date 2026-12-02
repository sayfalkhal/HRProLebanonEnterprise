# Server200 deployment target

The production client defaults to `https://server200:8788`. Port 8788 is the proposed application port and must be verified at deployment. The eventual Client installer can write a file named `host_config.json` next to the executable with `{"host":"https://server200:8788"}` or an approved HTTPS origin. Host configuration contains no database credentials. A real HTTPS certificate trusted by clients must include the deployed DNS name. This work has not contacted or configured Server200.

Deployment work remains: confirm the supported Windows Server version and DNS name, verify the port and certificate, create the least privilege Windows service identity, configure the private PostgreSQL endpoint and backups, then test a connection from an authorised Windows client. Validate under the actual license, network and account policies before production use.

Development keeps PostgreSQL at 127.0.0.1:55472 and the HTTP API at 127.0.0.1:8788. To run Flutter against the local development API, build with `--dart-define=HRPRO_DEV_LOOPBACK=true --dart-define=HRPRO_HOST=http://127.0.0.1:8788`. Normal builds have HTTPS as the default and reject non-HTTPS runtime host configuration.
