# Reference and development environment
- Softwave HR Solution (file version 3.0.0.0) was inspected as static resources only. Menu and report catalogues supplied vocabulary for contracts, attendance, leave, payroll, Lebanese tax and NSSF. Runtime screens, licensed integrations and formulas were not verified. No reference code or assets are reused.
- C:/HRProBuild/client-source is an existing incomplete Windows scaffold with no pubspec or Dart source at inspection. Existing projects are left in place.
- Git 2.56.0, PostgreSQL 17.11, Visual Studio 2022 Build Tools with VC x64 and Windows SDKs 10.0.19041.0 and 10.0.26100.0 were found. An Inno Setup compiler was found on the desktop. Existing PostgreSQL service is outside project development scope.
- Use a separate PostgreSQL cluster and isolated port for development. Only synthetic records are permitted in test fixtures. Windows installation and network configuration require separate release verification.
