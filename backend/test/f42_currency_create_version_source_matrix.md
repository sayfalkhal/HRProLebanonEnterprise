# F42 currency create receipt version source case

**Dependency:** W1 PR #520 at `c1ab8c961428f4946f825f0d587be5da171e849e`.
This standalone source assertion pins the create receipt contract
`{currency:{branch_id,active,version}}`: SQL returns `(id,version)`, the
config event uses the UUID at index 0, and the create response uses the integer
version at index 1 (initially `1`). It prevents returning a currency UUID under
the version field. Source test is **NOT RUN**; no production files changed.
