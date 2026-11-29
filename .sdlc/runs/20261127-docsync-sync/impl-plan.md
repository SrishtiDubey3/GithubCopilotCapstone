# Implementation Plan: DocSync

Status: DRAFT for human approval. Not approved. No G3 approval is recorded.
Run: 20261127-docsync-sync
Architecture: v8 with DR-071 to DR-077 corrections applied (`architecture.md`). Unreviewed.
Design review: the latest review (`design-review.md`, v8) is FAIL, BLOCKED_ESCALATED. It is preserved as FAIL and is not represented as PASS.
Workflow: lightweight development exception (`docs/lightweight-sdlc-workflow.md`, section 7). This plan does not claim strict framework completion.

## 1. Restriction and authorization

The strict workflow does not permit implementation without a genuine design review PASS. None exists for architecture v8. The human has authorized a lightweight development exception for preparing the implementation and testing the proposed design corrections. This plan is prepared under that exception and does not treat the exception as a PASS, a G2 approval or a G3 approval.

Implementation (Phase 4 onward) starts only after the human approves this plan and accepts the exception. Nothing in this plan changes `run-state.json`, `approvals.json`, hashes, stamps or the revision cap (2).

## 2. Constraints carried into every task

- Windows PowerShell 5.1 only. No PowerShell 7 syntax (`??`, `?.`, ternary, `&&`, `||`).
- Standard library only: `Invoke-WebRequest`, `ConvertFrom-Json`, `ConvertTo-Json`, `Get-FileHash`, `[System.IO.File]`, `[Uri]::EscapeDataString`. No third-party modules at runtime.
- Pester 5.x for tests. Mocked transport only in tests. No live API calls in automated tests.
- Credentials only from `DOCSYNC_GITHUB_TOKEN`, `DOCSYNC_ATLASSIAN_USER`, `DOCSYNC_ATLASSIAN_API_TOKEN` (SEC-1). Never in config, output, logs, errors or summaries.
- GET only. No redirects (`-MaximumRedirection 0`). TLS 1.2 forced. HTTPS site-root base URLs (DD-3).
- Output path must be `output/project-documentation.md` under the repository root (DD-2, SEC-6).
- Standalone REST auth is UNVERIFIED (ASM-010, DR-059, OQ-002). MCP evidence confirms content only.

## 3. Proposed file structure

```
src/docsync/
  DocSync.ps1                       ARCH-001 entry point, exit code mapping
  docsync.config.example.json       credential-free example configuration
  README.md                         setup, configuration, execution, demo, limitations
  modules/
    DocSync.Config.psm1             ARCH-002 load and validate JSON
    DocSync.Preflight.psm1          ARCH-014 config, path, identifier, collision checks
    DocSync.Credentials.psm1        ARCH-003 env vars, in-memory headers, redaction input
    DocSync.Http.psm1               ARCH-004 Invoke-DocSyncTransport seam, status mapping
    DocSync.Sanitize.psm1           ARCH-008 normalizer, redaction, Markdown escaping
    DocSync.Source.GitHub.psm1      ARCH-005
    DocSync.Source.Jira.psm1        ARCH-006 AC resolution (DD-4, DD-5, DD-9)
    DocSync.Source.Confluence.psm1  ARCH-007
    DocSync.Document.psm1           ARCH-009 deterministic rendering with markers
    DocSync.ExistingDocument.psm1   ARCH-010 Valid, Invalid, Missing classification
    DocSync.Sync.psm1               ARCH-011 orchestration and partial merge
    DocSync.Output.psm1             ARCH-012 safe write, backup, cleanup
    DocSync.Summary.psm1            ARCH-013 sanitized JSON summary and exit classification

tests/docsync/
  unit/                             one *.Tests.ps1 per module (Config, Preflight, Credentials, Http, Sanitize, GitHub, Jira, Confluence, Document, ExistingDocument, Sync, Output, Summary)
  integration/DocSync.Integration.Tests.ps1   end-to-end pipeline with mocked transport (TS-01 to TS-18)
  fixtures/github/                  repo.json, readme-200.json, readme-empty.json, readme-bad-base64.json, contents-root.json, contents-root-readme.json
  fixtures/jira/                    kan-4-issue.json (KAN-4 evidence, AC-001 to AC-015), jf-1.json to jf-7.json (AC extraction fixtures)
  fixtures/confluence/              page-200.json, page-missing-title.json
  fixtures/existing/                valid-document.md, invalid-document.md, placeholder-document.md
  TestHelpers.ps1                   mocked transport and fixture loader
```

Output and generated files:
- `output/project-documentation.md` is generated at runtime and is not committed. Add `output/` to `.gitignore` in T14.
- The example generated document is `docs/examples/project-documentation.example.md`, produced by the integration test from fixtures (T15).

## 4. Tasks

Dependencies are hard prerequisites. Tasks with no dependency can start in any order after approval. Each task is executed sequentially in the foreground, with no background or nested agents.

| ID | Task | Depends on | Files | Requirements and ACs | Tests |
|----|------|-----------|-------|----------------------|-------|
| T00 | Test harness: mocked `Invoke-DocSyncTransport`, fixture loader, KAN-4 and JF-1 to JF-7 fixtures | none | `tests/docsync/TestHelpers.ps1`, `tests/docsync/fixtures/**` | NFR-003 (AC-007) | used by all |
| T01 | JSON configuration load and validation (ARCH-002). Mandatory keys, default `http.timeoutSeconds` 30, range 5 to 120, output path rules | T00 | `DocSync.Config.psm1`, unit test | FR-001 (AC-013) | TS-13, TS-17 |
| T02 | Preflight (ARCH-014): identifier regexes (SEC-10), owner and repo rules (SEC-5), output path under `output/` and no reparse points (SEC-6), temp and backup collision checks (6.6, DR-073). Returns REFUSED (exit 2) before any transport call | T01 | `DocSync.Preflight.psm1`, unit test | FR-001 (AC-013), FR-001, NFR-001 | TS-12(b), TS-13 |
| T03 | Secure credentials (ARCH-003): read the three env vars, build Basic and Bearer headers in memory (SEC-9), report AUTH_CREDENTIAL_MISSING per source with no network call (DD-10) | T01 | `DocSync.Credentials.psm1`, unit test | NFR-001 (AC-008) | TS-11, TS-16 |
| T04 | HTTP seam (ARCH-004): GET only, `-MaximumRedirection 0`, TLS 1.2, per-request timeout, status to category mapping (401/403 AUTH_FAILED, 404 NOT_FOUND, timeout TIMEOUT, other 4xx and 5xx API_ERROR, transport NETWORK_ERROR, 3xx) | T01 | `DocSync.Http.psm1`, unit test | FR-007 (AC-003), NFR-003 | TS-04, TS-06 |
| T05 | Normalizer and redaction (ARCH-008): DD-7 steps 1 to 6, Markdown escaping, redaction of GitHub token, Atlassian user and token, `Authorization` values and Basic base64 (SEC-2, DR-075) | none | `DocSync.Sanitize.psm1`, unit test | FR-004 (AC-010), NFR-001 (AC-008) | TS-11 (redaction cases), TS-14 normalizer cases |
| T06 | GitHub source (ARCH-005): repository GET, DD-6 README procedure (empty content, malformed content, confirmed absence, failed listing, DR-071, DR-072, DR-077), description and default branch Not Available | T03, T04, T05 | `DocSync.Source.GitHub.psm1`, unit test, fixtures | FR-002 (AC-009), FR-007 (AC-002, AC-003) | TS-01, TS-02, TS-04, TS-05(a to g) |
| T07 | Jira source (ARCH-006): issue GET with validated key, returned `key` check, summary and status required, DD-4, DD-5, DD-9 AC resolution, 6.4 ordered rule, empty AC is Not Available | T03, T04, T05 | `DocSync.Source.Jira.psm1`, unit test, JF fixtures | FR-003 (AC-014), FR-007 (AC-002, AC-003) | TS-03, TS-04, TS-14 (JF-1 to JF-7), KAN-4 fixture |
| T08 | Confluence source (ARCH-007): page GET `<site>/wiki/api/v2/pages/<id>?body-format=storage`, title required, body Not Available when empty, DD-7 normalizer. The `/wiki/api/v2` path is UNVERIFIED (OQ-002) and is isolated to one constant | T03, T04, T05 | `DocSync.Source.Confluence.psm1`, unit test | FR-004 (AC-010), FR-007 (AC-002, AC-003) | TS-01, TS-02, TS-05(a), TS-06 |
| T09 | Deterministic Markdown rendering (ARCH-009): fixed section order GitHub, Jira, Confluence; per-section markers; no timestamps, run IDs or durations (Q-011); identical input gives identical bytes | T05 | `DocSync.Document.psm1`, unit test | FR-005 (AC-001), NFR-004 (AC-005) | TS-01, TS-09 |
| T10 | Existing document (ARCH-010): classify target as Valid, Invalid or Missing; read per-section blocks; extract a previously retrieved section for a failed source | T09 | `DocSync.ExistingDocument.psm1`, unit test, existing fixtures | FR-006 (AC-005, AC-006), FR-007 (AC-012) | TS-07, TS-10 |
| T11 | Sync orchestration and partial merge (ARCH-011): run sources in order, failed source uses existing block (valid document) or "Source unavailable" placeholder (none), successful sources update, `AllSourcesSucceeded` passed to writer. All-failed run does not write (6.1 step 5, DR-051) | T06, T07, T08, T09, T10 | `DocSync.Sync.psm1`, unit test | FR-006, FR-007 (AC-003, AC-004, AC-012), FR-005 | TS-07, TS-08, TS-18 |
| T12 | Safe write (ARCH-012): temp file, backup with hash verification for Invalid targets (DD-8), rename, cleanup of own files only, runtime collision is exit 1 with no overwrite (DR-073). Never reached when all sources failed | T02, T10 | `DocSync.Output.psm1`, unit test | FR-007 (AC-004), FR-006 | TS-08, TS-12(a, c) |
| T13 | Sanitized JSON summary (ARCH-013): per-source SUCCESS or FAILED with category, NOT_ATTEMPTED only when REFUSED before network (DR-074), exit classification (DD-10), no timestamps or secrets (Q-011, SEC-2) | T11, T12 | `DocSync.Summary.psm1`, unit test | FR-008 (AC-012, AC-015), NFR-001 (AC-008) | TS-15, TS-11 (summary) |
| T14 | CLI entry point (ARCH-001): `-ConfigPath` parameter, call pipeline, print summary to stdout, map to exit codes 0, 1, 2, 3, 4. Add `output/` to `.gitignore` | T01 to T13 | `src/docsync/DocSync.ps1`, `.gitignore` | FR-001 to FR-008, NFR-002 (AC-011) | TS-01, TS-13 (exit codes) |
| T15 | Integration tests and example output: end-to-end scenarios TS-01 to TS-18 through the CLI with mocked transport. Generate the example document once from fixtures for `docs/examples/project-documentation.example.md` | T14 | `tests/docsync/integration/DocSync.Integration.Tests.ps1`, `docs/examples/project-documentation.example.md` | all FR, NFR, AC | TS-01 to TS-18 |
| T16 | Unit test completion and independence check: each module tested with its transport and file system doubles (NFR-002, AC-011). Confirm no test makes a live call | T01 to T13 | unit tests | NFR-002 (AC-011), NFR-003 (AC-007) | all unit suites |
| T17 | Documentation: README with setup (PowerShell 5.1, Pester 5.x, env vars, example config copy), execution commands, exit codes, failure categories, limitations (UNVERIFIED items), demonstration procedure | T14 | `src/docsync/README.md` | NFR-001 (AC-008) | documentation review only |
| T18 | Validation run and evidence: run Pester, record real pass, fail and skip counts, and the requirements-to-test matrix. Report any failing or unexecuted test as is | T15, T16, T17 | `tests/docsync/`, evidence file under `.sdlc/runs/20261127-docsync-sync/` | all | full DocSync Pester run |

Open optional findings in `design-review.md` (DR-077 to DR-091) that are test or documentation gaps are covered by T16 and T17. Design-level items are not implemented until a design review resolves them.

## 5. Example configuration and commands

Example configuration `src/docsync/docsync.config.example.json` (no credentials):

```json
{
  "github": { "owner": "example-owner", "repo": "example-repo" },
  "jira": { "baseUrl": "https://example.atlassian.net", "key": "KAN-4", "acField": null },
  "confluence": { "baseUrl": "https://example.atlassian.net", "pageId": "655361" },
  "output": { "path": "output/project-documentation.md" },
  "http": { "timeoutSeconds": 30 }
}
```

Credentials are never in the file. They are set in the shell for the session, for example `$env:DOCSYNC_GITHUB_TOKEN = '<token>'`, and are not echoed.

Commands (run from the repository root, Windows PowerShell 5.1):

```
powershell.exe -NoProfile -ExecutionPolicy Bypass -File src\docsync\DocSync.ps1 -ConfigPath src\docsync\docsync.config.example.json
Invoke-Pester -Path tests\docsync -Output Detailed
```

## 6. Traceability: requirements to tasks and tests

| Requirement | Acceptance criteria | Tasks | Tests |
|-------------|--------------------|-------|-------|
| FR-001 | AC-013 | T01, T02, T14 | TS-13, TS-17 |
| FR-002 | AC-009 | T06 | TS-01, TS-02 |
| FR-003 | AC-014 | T07 | TS-03, TS-14 (JF-1 to JF-7) |
| FR-004 | AC-010 | T05, T08 | TS-01, TS-02, TS-05(a) |
| FR-005 | AC-001 | T09, T11, T12 | TS-01 |
| FR-006 | AC-005, AC-006 | T09, T10, T11 | TS-09, TS-10 |
| FR-007 | AC-002, AC-003, AC-004, AC-012 | T04, T06, T07, T08, T11, T12 | TS-02, TS-04 to TS-08, TS-12, TS-16, TS-18 |
| FR-008 | AC-012, AC-015 | T11, T13 | TS-07, TS-15 |
| NFR-001 | AC-008 | T03, T05, T13 | TS-11, TS-15, TS-16 |
| NFR-002 | AC-011 | T01 to T13 (module boundaries) | unit suites per module (T16) |
| NFR-003 | AC-007 | T00, T04, T16 | all TS-01 to TS-18 with mocks |
| NFR-004 | AC-005 | T09 | TS-09 |

Every FR, NFR and AC (AC-001 to AC-015) maps to at least one task and one test. The mapping is consistent with architecture section 7.1.

## 7. Verification plan

- Unit tests: one suite per module. No live calls.
- Integration tests: TS-01 to TS-18 through the CLI, with the mocked transport. Each scenario asserts exit code, summary, output bytes and transport call count.
- Credential test: every credential value is checked against stdout, stderr, output file and summary (TS-11, DR-075).
- Repeat and change tests: identical input twice gives identical bytes (TS-09). A changed Jira description updates only that section (TS-10).
- Real evidence: T18 records the actual Pester output. Failing or skipped tests are reported as they are.

## 8. Open items and blockers

| Item | Status | Effect |
|------|--------|--------|
| Strict design review PASS | Not present. v8 review is FAIL. Corrections are unreviewed | Implementation requires the human to accept the lightweight development exception |
| OQ-001 Dedicated Jira AC field | Unverified | Code reads `jira.acField` first if set. Otherwise the heading rule applies |
| OQ-002 and DR-044 `/wiki/api/v2` | Unverified | Isolated to one constant. Live check needs human credentials |
| DR-059 GitHub Bearer header | Unverified | Live check needs human credentials |
| Live standalone REST authentication | Not verified. MCP access does not prove standalone auth (ASM-010) | Automated tests use mocks only. Live run is a human step |
| Revision cap | Exceeded in the strict record (reviewer counted 7 against cap 2). Not raised | No further automatic architecture revision. Any blocker is reported, not revised |
| Commits and pushes | Not performed | Requires human authorization |

## 9. Approval

Status: DRAFT. Awaiting human approval of this plan, the proposed file structure, and the lightweight development exception. No approval is recorded here, and no approval is written to `approvals.json`.
