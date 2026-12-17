# Branch-consolidation archive — 2026-12-17

Owner-requested administrative cleanup; keep main and six held task refs. This archive is source-review only, NOT RUN. No functional files, migrations, or live dashboard are modified. Original main b56abfa2c83025eff63009d3f08d64257b3adf02.

- 95 branches historically reachable from original main.
- 10 additional branches have byte-identical changed paths.
- 4 payroll branches have all added source lines represented and merge evidence on original main (T058 #817, T059 #812, T060 #819, T061 #831); newer main retained.
- 3 integration branches contain divergent dashboard snapshots preserved verbatim in this directory. Do not treat older dashboards as current state.
- 6 held task branches remain independent: policy, dependency, source, and payroll blockers are not resolved. No functional acceptance claimed.

The consolidation commit preserves obsolete non-held branch history using merge parents; its file tree retains original main plus this static archive. No force push or direct main write. Deletion is a later operation after ref/history verification and protection/PR review. No branch deletion is represented here as complete.

## Retained refs

- `main` — `b56abfa2c83025eff63009d3f08d64257b3adf02`
- `task/T050-atomic-leave-approval` — `305d457b7a1ca2a1ee34495ab3870b709fbdfddb`
- `task/T051-leave-reversals` — `2bbdeaa564b6d71f5092f85e76391d30f3e0b32d`
- `task/T052-leave-reconciliation` — `330f9a2c33a7c36bd741b6d859a5f30a91ac1d02`
- `task/T056-compensatory-leave-integration` — `056c54203799864842afd94b3914799b8e3fc840`
- `task/T064-payroll-locking` — `54a664aa01f067fa2b66661c446f76a0194ad6e4`
- `task/T076-payroll-integration` — `53f9657bdd81637f08bd11511e84c50ee7b6a633`

## Old branch heads recorded before cleanup

| Branch | Original commit | Evidence |
|---|---|---|
| `backup/main-2026-12-14-post-batch-pre-dashboard` | `af79ab31ac2952e0fd37de4b7a3911e3f2c638aa` | ancestor of original main |
| `backup/main-2026-12-14-pre-consolidation` | `cd4f46b92b369715995135b9fcb4ed1473dbebb0` | ancestor of original main |
| `backup/main-2026-12-14-pre-dashboard` | `65689c4f264af6dfcf0e964d9fa70defb7e5c33f` | ancestor of original main |
| `backup/main-2026-12-14-pre-final-nine` | `8372662da0d859c366eb24a3833c9017c56fb950` | ancestor of original main |
| `backup/main-2026-12-14-pre-main-publish` | `cd4f46b92b369715995135b9fcb4ed1473dbebb0` | ancestor of original main |
| `backup/main-2026-12-14-pre-publish-final-nine` | `8372662da0d859c366eb24a3833c9017c56fb950` | ancestor of original main |
| `backup/main-2026-12-14-pre-six-followup` | `b56abfa2c83025eff63009d3f08d64257b3adf02` | ancestor of original main |
| `docs/final-nine-dashboard-2026-12-14` | `662af50061ea1a11031deebea2a378409c8a5921` | ancestor of original main |
| `integration/T060-actual-payroll` | `7c068998c302e5dcdbd536144e969a4e4d1ec730` | reviewed T058/T059/T060 changes already integrated; compare against existing main commits |
| `integration/T069-income-tax-validation` | `bf96f5960e2d88faa84e470625ea34487488ff09` | all changed paths byte-identical to original main |
| `integration/consolidation-2026-12-13-b` | `42b4ef66c0ff5283e19af983b7dc34835588350f` | archived dashboard snapshot; functional paths identical |
| `integration/consolidation-2026-12-13-final` | `c1b396dc0aeec80161abf77433d6f0af1648dc15` | ancestor of original main |
| `integration/consolidation-2026-12-13` | `79b1bc73ab3446772c90dad25a2289d6f752abd1` | ancestor of original main |
| `integration/consolidation-2026-12-14` | `699ded08517a5512f04b1ca76b5a120bbd5e133d` | archived dashboard snapshot; functional paths identical |
| `integration/consolidation-dashboard-2026-12-13` | `130b4d24c54719fdfd1872e3b9aaa65f5a877466` | ancestor of original main |
| `integration/consolidation-dormant-2026-12-14` | `0bb301d1ae9ab929ac530abf87d108d098fa26b4` | ancestor of original main |
| `integration/dashboard-post-consolidation-2026-12-14` | `a94f56e1a83e59d24df36893b31d95e48859cbc0` | ancestor of original main |
| `integration/final-nine-2026-12-14` | `655dd4a2affd703afa65a3809defb377276d1153` | ancestor of original main |
| `integration/final-nine-grants-2026-12-14` | `327d504ae2cf7e2e1220279686c5d9daa25a7ea2` | ancestor of original main |
| `integration/revert-bad-tree-2026-12-13` | `7b6cc12e4a929182b280fdfe6960b90ffbc88c03` | ancestor of original main |
| `integration/six-followup-2026-12-14` | `29cf3b6e65c1136ce3e6a1f31c32b805732657f8` | archived dashboard snapshot; functional paths identical |
| `task/T001-recruitment` | `da043814435adc9bf4347bfe22c097f401084e99` | ancestor of original main |
| `task/T002-leave-balance` | `1d28aad136cb2e63e28bb9a82f47d9ad59fe7ae2` | ancestor of original main |
| `task/T003-payroll` | `5266c30b960535e5933b3ebea5b97665090cf2d5` | ancestor of original main |
| `task/T004-training` | `64c83a82b3abea1a4ff0282c0bfd211ce08ed08f` | ancestor of original main |
| `task/T005-referral-contract` | `7b8da1d86d97946c2aca2351b934e0ead93b041c` | ancestor of original main |
| `task/T006-leave-validation` | `b28611f1aa1ab7382e90ad668f845d8566c2f165` | ancestor of original main |
| `task/T007-payroll-fx` | `a64bbd3666c79e7c1686bfcaef22a4d1b1740200` | ancestor of original main |
| `task/T008-training-result-link` | `6a8d117ac52593d91afcaa0b0dbf7defc727d2a5` | ancestor of original main |
| `task/T009-referral-state` | `c16567334d625aa07fe3c36697cf2f3a5e94a9d5` | ancestor of original main |
| `task/T010-leave-consumption` | `e089921009b9e8dc0fd3fc96530ace452d83b785` | ancestor of original main |
| `task/T011-payroll-overflow` | `ddff9fdc272cb8c28f7e9998d840836ebe51fad1` | ancestor of original main |
| `task/T012-training-linkable-results` | `174116a8d324758d10abcbb1609b9dc384f091b7` | ancestor of original main |
| `task/T013-referral-client` | `6aa8b8585b1d5c39a4ba8b58a67160ba11deb7ab` | ancestor of original main |
| `task/T014-leave-period-validation` | `6071ae3e54c6daf54f79fb64cb6efbb690e2a866` | ancestor of original main |
| `task/T015-tax-validation` | `6cae06350dde5aa0cfaa54f664028cc12b258b59` | ancestor of original main |
| `task/T016-training-link-ui` | `f603962289b44132df8230e1b76f4010bfb76607` | ancestor of original main |
| `task/T017-company-settings` | `5ea6debc1d64cdd72992ad2c397c21d1f67a0da9` | ancestor of original main |
| `task/T018-company-branch-isolation` | `f227b5646bd1f6fed98b59c1e6e28c6c7cc78706` | ancestor of original main |
| `task/T019-organization-tree` | `49a44cc9dd7b891e4b7d74bdc18d5c7561933106` | ancestor of original main |
| `task/T020-job-titles-grades` | `74401ed34ceaafbf7bac9991a0c17b7cab554ca8` | ancestor of original main |
| `task/T021-employment-types` | `889b71ac95f55fc80756380d012b958da39e095c` | ancestor of original main |
| `task/T022-employee-private-data` | `71694d19d54bd29273bc648118a7312c49716787` | ancestor of original main |
| `task/T023-employee-lifecycle` | `83d7ab32e2eae9fe41d651b11418b89f69bba5db` | ancestor of original main |
| `task/T024-permission-matrix` | `cda77fedf9041ed396684e78a498419df2f89ce8` | ancestor of original main |
| `task/T025-roles-delegation` | `9274fd50bf1982c2700bc51fd0de1e5c9443d2b4` | ancestor of original main |
| `task/T026-promotions-compensation` | `14954a854544eb9da8175273dd5ca4455e781e79` | ancestor of original main |
| `task/T027-employee-transfer` | `2f5538e8957fe96f288271e1769cfb3e0cc77a5c` | ancestor of original main |
| `task/T028-contract-versions` | `6c7a4a5b95ba1460709d7ad98004e8c2893e8a8b` | ancestor of original main |
| `task/T029-contract-print-signature` | `d3c89e51d375bbe3517d432f2063a965171a1555` | ancestor of original main |
| `task/T030-employee-documents` | `89d52dfa380cfa710b178e9d8fd6a9061e6db311` | ancestor of original main |
| `task/T031-employee-import-bulk` | `79b6885df22f9aee408a9baa11fced5d45737379` | ancestor of original main |
| `task/T032-hr-integration` | `2e17b64edfb58a65fd80acce2d5b355eef24bcc2` | ancestor of original main |
| `task/T033-attendance-device-contract` | `292682eb1f0c26c5bbc0276fe71a3235c90aeec6` | ancestor of original main |
| `task/T034-zkteco-connector` | `56b2b9c560084c42343401a1298e521fe2accf98` | ancestor of original main |
| `task/T035-attendance-device-management` | `35f8bf84295da0743dbaef704a2618651d1b8225` | ancestor of original main |
| `task/T036-attendance-punch-import` | `5755f3dd6ae52bb0f875a4747ba9e894faffc241` | ancestor of original main |
| `task/T037-attendance-pull-recovery` | `8c8d02cea72e05d99a5ec18525e122e6c530ba01` | ancestor of original main |
| `task/T038-attendance-anomalies` | `c1b8e92b71e8bf1b5132c1189903132570bee616` | ancestor of original main |
| `task/T039-attendance-period-lock` | `2c8db70ee0edd61641d0b419178aa16e5c6c4b68` | ancestor of original main |
| `task/T040-attendance-corrections` | `aec8c8095def250694e4c63e879c77cfe2d67b03` | ancestor of original main |
| `task/T041-work-shifts` | `580184c875235188e1668146f98f0a7b5133875d` | ancestor of original main |
| `task/T042-attendance-breaks` | `ec7888834ae8bcafeb14734304a5d5c26f1a2823` | ancestor of original main |
| `task/T043-bulk-shift-assignment` | `26367fbe9b21d377ca3cfbdd9354eabfd1f9d5cf` | ancestor of original main |
| `task/T044-shift-swap-approvals` | `0c694481e5f78a9a38e0c40afa538f863704c258` | ancestor of original main |
| `task/T045-holiday-applicability` | `7105951d4b43fb555179524c0fa60479e70301dc` | ancestor of original main |
| `task/T046-leave-policies` | `411b542e84d7970b46b4127fb12cd9f00b64017e` | ancestor of original main |
| `task/T047-leave-consumption-facts` | `5fc79054e803977ec04fef9042ee6585f92b14c0` | ancestor of original main |
| `task/T048-leave-consumption-ledger` | `a7fe3ab1a0c95d2625a1d92477d1d12efc9eee71` | ancestor of original main |
| `task/T049-leave-lot-allocation` | `4d176f7feee22fab1bfe37d8e5c472760902e9c8` | ancestor of original main |
| `task/T053-partial-day-leave` | `e630dd83792550157b5df92c30c5ca1afb043793` | ancestor of original main |
| `task/T054-compensatory-leave` | `56334e57eed21cc60993823c359ad012d90fd99d` | ancestor of original main |
| `task/T055-overtime-approvals` | `a157239d75df47b2fab4a3fdc108a15abdc756f5` | ancestor of original main |
| `task/T057-payroll-components` | `9d70294c5fbe749766843c55f162eef718fc887d` | ancestor of original main |
| `task/T058-payroll-formulas` | `7934b59faf29b2dc64547b9ef4cbe30b5073189e` | reviewed T058/T059/T060 changes already integrated; compare against existing main commits |
| `task/T059-payroll-cycles` | `5bae7f62b6d24aae7bbcee4bfe7fa0dfc9cf449f` | reviewed T058/T059/T060 changes already integrated; compare against existing main commits |
| `task/T060-actual-payroll` | `d6bebb558e0ae77616407c996df78fcd3208bb1c` | reviewed T058/T059/T060 changes already integrated; compare against existing main commits |
| `task/T061-payroll-actual-integration` | `a5418892e43a16d505b0fe5bc2bc28d6d7ff7f0a` | ancestor of original main |
| `task/T062-currency-rounding` | `47c15e71835517a89ed0fcce41f140638fcc313c` | ancestor of original main |
| `task/T063-payroll-fx-contract` | `5715ff8cdf2fb09c1e69e0879bbd2077b579995e` | ancestor of original main |
| `task/T065-payroll-payslips` | `7b89c2b420d6ae87b6ff6bec34ba023689cf1e0b` | all changed paths byte-identical to original main |
| `task/T066-payroll-payments` | `3cc7c4e01d18a9beebbf58cc9e1460a3867b83fb` | ancestor of original main |
| `task/T067-bonuses-commissions` | `9623439ddcecc9f5a35bd80cde71d7afe3ba1b67` | ancestor of original main |
| `task/T068-lebanese-tax-requirements` | `d7c801e608a60f8449d016da15d6e3a374a6192a` | ancestor of original main |
| `task/T069-income-tax-engine` | `71e648bbe8f6b679ffdaacfda69275aceb72cd34` | all changed paths byte-identical to original main |
| `task/T070-nssf-eligibility` | `b8c2f17c574ab5dc55ed980986eb65f8f4e54167` | ancestor of original main |
| `task/T071-nssf-policies` | `ad7552c174564f7b3a0203245f4717b159c629ae` | all changed paths byte-identical to original main |
| `task/T072-employee-benefits` | `dae27e3b704f80b0e05016a1b1501a55a10387ee` | all changed paths byte-identical to original main |
| `task/T073-employee-loans` | `ee3502308b6d0ba50143478d3d30a893e2b3b1cb` | all changed paths byte-identical to original main |
| `task/T074-payroll-corrections` | `ea91296a9a735a17a3d496e317c4c2cfbe3ce73a` | ancestor of original main |
| `task/T075-end-of-service` | `cc77bf7f252f42a5ae4e092edac41a7e625f3ddb` | ancestor of original main |
| `task/T077-staffing-plans` | `228ec779f313a4303823446fe7be0861305c88b9` | ancestor of original main |
| `task/T078-recruitment-requests` | `8e9c124fab323fb43716ac0d9dbe075b3be4c4b5` | all changed paths byte-identical to original main |
| `task/T079-candidate-identity` | `7486a73d5fbbe62acaa82320ef181e6340664ee0` | ancestor of original main |
| `task/T080-candidate-identity-schema` | `a495f18057b149dfb3519bcf1553c9e0be60d20f` | ancestor of original main |
| `task/T081-candidate-invitations` | `ed1e6fff30fd9687ac82bf4b2da9cdd1caf47dfc` | ancestor of original main |
| `task/T082-candidate-portal` | `9be2976bcc67dfae0b7e72a41dac29417f1dfb88` | ancestor of original main |
| `task/T083-candidate-review` | `745a7cf8505733abe9217774dc48e48351b28b5e` | ancestor of original main |
| `task/T084-recruitment-interviews` | `854f3580f81baf3d0586efad7d52b8c8a995e452` | all changed paths byte-identical to original main |
| `task/T085-offer-contract` | `04eb47cd37c1c6fcfbbdea57b302523460f65985` | ancestor of original main |
| `task/T086-offer-lifecycle` | `682e09200f7580db4820e241844213bf8207b4ec` | ancestor of original main |
| `task/T087-employee-onboarding` | `dab34622ee9ba388c63385e6c1ae079e872fcf5b` | ancestor of original main |
| `task/T088-referral-schema` | `dd9c452f6eb99c66da46c7cacec86b670045eaa0` | ancestor of original main |
| `task/T089-referral-security` | `ba679644219f8f9dce6f9923fc4d532d864bda2d` | ancestor of original main |
| `task/T090-referral-data` | `7abd153b9e8d910b7af5860b50bca2997875f94b` | ancestor of original main |
| `task/T093-onboarding-templates` | `3231e30309ba8ac5ef9fdae72ef2e75347f0cf37` | ancestor of original main |
| `task/T094-onboarding-progress` | `147f7bfa1f51c0c740f5553f04e47552439a2008` | ancestor of original main |
| `task/T095-employee-skills` | `93e893b241668cb2d4cbfbf0c09c1f600c4297c8` | ancestor of original main |
| `task/T097-exit-interview` | `f029ec4cd63ede6bc4bc0e643f327ae3941e8996` | ancestor of original main |
| `task/T101-expense-claims` | `e139f14b838b3d0b39c6f947d53021d8aa026794` | all changed paths byte-identical to original main |
| `task/T114-employee-assets` | `31f4e11c4e72dcde92efbb6b83caa1c993878ad9` | all changed paths byte-identical to original main |
| `task/000-governance-multi-manager` | `b2864397f4c0d2e622c487d8af209dafe59f346e` | ancestor of original main |
