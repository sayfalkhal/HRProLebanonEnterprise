# Printing employee contracts

The Employee Contracts screen provides a language menu for Arabic, English, and French. Printing is available to users who can read sensitive employee information. The app builds an A4 PDF from the saved contract record, asks where to save it, and opens it in the Windows default PDF viewer so the user can print it.

The labels and standard contract fields are localized. Position names, work locations, and free-text terms remain exactly as entered; the app does not machine-translate or add legal clauses. The document shows the saved contract status and leaves employer and employee signature lines blank. It states that the generated printout does not itself certify a handwritten signature. For an executed copy, attach and download the scanned signed file through the signed-copy workflow.

Arabic PDFs use the PDF library's Arabic shaping path. With `pdf` 3.12.0, compile Flutter tests and the Windows release with `--dart-define=use_bidi=false`; the package then uses its Arabic shaping implementation instead of the default bidi normalizer, which fails on some Arabic combining marks. The contract and employee PDF tests must be run with the same define used for the release build.

The PDF is not password-protected. The Windows Save As dialog lets the authorized user choose the output location, and saved files inherit the confidentiality of their contents.
