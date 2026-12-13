# Signed contract files

A manager can attach a scanned or digitally signed copy from a signed contract record. The API accepts PDF, JPEG, or PNG files up to 10 MB and verifies that the file signature matches its declared type and extension. The link records the exact signed contract version. Draft, stale, and non-contract files are rejected.

The file bytes and metadata use the existing encrypted employee-document store. A relational key ties the document to the employee, contract, and signed version; the contract screen shows the file name and version without loading the file contents. Downloads use the existing audited document endpoint. Archived files no longer appear in the contract list.

Upload requires employee-management and sensitive-read access; listing and download require sensitive-read access. Each attachment also updates the employee document history and audit trail. The feature does not create, sign, or alter contract terms; authorized staff must first record the contract as signed through the separate approval workflow.
