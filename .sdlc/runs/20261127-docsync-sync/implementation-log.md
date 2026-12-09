# Implementation Log — DocSync

Mode: **lightweight development exception** (approved by the user for development only). This is not a design review PASS, not a G2 approval, and not completion of the strict SDLC run. Architecture v8 design review remains FAIL. Nothing has been committed or pushed.

Environment: Windows PowerShell 5.1.26100, Pester 5.7.1. Execution policy `Restricted` is bypassed per process with `-ExecutionPolicy Bypass`.

## Work completed

| Area | Files | Summary |
|---|---|---|
| Configuration | `src/docsync/modules/DocSync.Config.psm1`, `docsync.config.example.json` | JSON validation; mandatory `github.owner`, `github.repo`, `jira.issueKey`, `confluence.pageId`, `output.path`; timeout default 30 (range 5–120); credential-like keys refused |
| Credentials | `DocSync.Credentials.psm1`, `DocSync.Sanitize.psm1` | Reads `DOCSYNC_GITHUB_TOKEN`, `DOCSYNC_ATLASSIAN_USER`, `DOCSYNC_ATLASSIAN_API_TOKEN`; builds Basic auth; redacts all derived values |
| HTTP | `DocSync.Http.psm1` | `Invoke-WebRequest` with `-MaximumRedirection 0` and `-TimeoutSec`; maps 401/403 → AUTH_FAILED, 404 → NOT_FOUND, timeout → TIMEOUT, others → API_ERROR or NETWORK_ERROR |
| GitHub | `DocSync.Source.GitHub.psm1` | Repository metadata, then README; confirmed absent README → Not Available (AC-002); other failures follow AC-003 |
| Jira | `DocSync.Source.Jira.psm1`, `DocSync.Text.psm1` | Key, summary, status, description; acceptance criteria from configured dedicated field, else heading rule (JF-1, JF-2) |
| Confluence | `DocSync.Source.Confluence.psm1` | Page title and body via `/wiki/api/v2/pages/{id}?body-format=storage` (prefix unverified) |
| Normalization and document | `DocSync.Document.psm1`, `DocSync.Text.psm1` | Deterministic Markdown with GitHub, Jira, Confluence sections |
| Existing document and output | `DocSync.ExistingDocument.psm1`, `DocSync.Output.psm1`, `DocSync.Preflight.psm1` | Partial preservation; write only on change; timestamped retained backup for unrecognized documents; `.docsync-tmp` and `.docsync-replaced` used for atomic replace |
| Summary | `DocSync.Summary.psm1` | Sanitized JSON summary with per-source status and category |
| Orchestration and CLI | `DocSync.Sync.psm1`, `src/docsync/DocSync.ps1`, `modules/Import-DocSyncModules.ps1` | Exit codes 0, 1, 2, 3, 4; module loader |
| Tests | `tests/docsync/Units.Tests.ps1`, `Sync.Tests.ps1`, `TestHelpers.ps1`, `fixtures/jira/*` | 51 tests (28 unit, 23 integration) |
| Documentation | `src/docsync/README.md`, `docs/examples/project-documentation.example.md`, `.gitignore` | Setup, run, exit codes, output, backup behaviour, live-integration steps; sample from the mocked demo; traceability allowlist |

## Changes made in this final pass

1. **Backup retention:** removed deletion of the verified backup. The backup is named `<target>.<yyyyMMdd-HHmmssfff>.docsync-backup`, created with CreateNew, hash-verified before replacement, and kept afterwards. A collision aborts before replacement (`-BackupStamp` makes this testable).
2. **Configuration consistency:** standardized on `jira.issueKey` in architecture TS-17 (`.sdlc/runs/20261127-docsync-sync/architecture.md`, line 260), code, example config, README and tests.
3. **Traceability allowlist:** `.gitignore` line 15 re-includes `traceability.md` only under date-prefixed run folders. `git check-ignore` confirms it is not ignored. `approvals.json` and `run-state.json` remain ignored.
4. **Defect V-1:** Jira acceptance criteria rendered as one bullet. Fixed at the call site in `DocSync.Source.Jira.psm1`. AC-014 test now counts 15 separate bullets.
5. **Defect V-2:** redaction missed user, plain pair and encoded Basic values. Fixed in `DocSync.Sanitize.psm1`. DR-075 test added.
6. **Test gap closure:** AC-009, AC-010, AC-014 assertions; HTTP 401, 403, 404, timeout; backup retention and collision; redaction in output and summaries; AC-012 positive test; AC-013 default timeout and missing identifier.
7. **README refresh:** backup wording, preflight suffixes, live-integration steps.
8. **Redaction correction (final step):** `Bearer` and `Basic` regex redaction requires at least 16 token characters, so "Basic usage" and "Bearer token" are no longer rewritten. Literal and `Authorization:` header redaction are unchanged. Regression tests added for prose pass-through and credential-shaped redaction. A focused independent review returned APPROVE with no BLOCKING or HIGH defects. A residual MEDIUM is recorded as a known limitation.

## Known gaps carried forward

- Live REST authentication and endpoint paths were confirmed by the owner's live run (owner-reported; OQ-001, OQ-002/DR-044, DR-059).
- Architecture v8 design review remains FAIL. No PASS is claimed.
- Final review step: first independent foreground `code-review` verdict CHANGES_REQUESTED with no BLOCKING defects. The MEDIUM redaction over-match was corrected and re-reviewed (APPROVE). Other findings are recorded in code-review.md and remain open. The live run is owner-reported. Suite rerun after the redaction correction: 49 passed, 0 failed, 0 skipped. Credential-pattern scan of committable paths (names and counts only): the only `ghp_` match is a synthetic test fixture. `src/docsync/README.md` lines 20 to 22 hold placeholder or variable assignments with no literal values.

## Evidence

- Pester: 51 passed, 0 failed, 0 skipped (PS 5.1.26100, Pester 6.2.0, final verified run). See [verification-report.md](./verification-report.md).
- Mocked demo: 4 runs, exit codes 0, 0, 3, 4; repeat hash identical; all-source failure leaves document unchanged; zero credential matches.

### Live-run defect fix (owner-reported run)
- Owner's manual run: GitHub, Jira and Confluence all `OK`, but `exitCode: 1` and `outputWritten: false`.
- Root cause: no code path created the `output\` directory. `Write-DocSyncDocument` used `CreateNew` on `output\project-documentation.md.docsync-tmp`, which threw a missing-directory exception. The catch returned `INTERNAL_ERROR`, which maps to exit 1.
- Fix: `Write-DocSyncDocument` creates the target directory inside its existing `try` block before any write. Existing-file, backup and collision behaviour is unchanged.
- Regression: "creates a missing output directory and writes the document (exit 0)" in `tests/docsync/Sync.Tests.ps1`. It failed (exit 1) before the fix and passes after it.
- Known limitation: the write-error path reports only the sanitized `INTERNAL_ERROR` category and does not name the underlying cause. This is intentional, to avoid leaking paths.
- Traceability: see [traceability.md](./traceability.md).

### Encoding fix (UTF-8 response bodies)
- Symptom (owner-reported live output): the Confluence title rendered as `DocSync â Project` instead of `DocSync — Project`.
- Root cause: Windows PowerShell 5.1 `Invoke-WebRequest` decodes `Content` as ISO-8859-1 when the response has no charset. `RawContentStream` holds only the body bytes, not the headers.
- Fix: `ConvertTo-DocSyncResponseText` in `src/docsync/modules/DocSync.Http.psm1` decodes `RawContentStream` as UTF-8 and falls back to `Content` when the stream is unavailable.
- Verification: a real local HTTP listener returning UTF-8 JSON without a charset gave `DocSync — Project` under Windows PowerShell 5.1 after the fix. The unit regression test "decodes UTF-8 response bodies even when Windows PowerShell mislabels the charset (em dash)" covers the helper. Suite: 51 passed, 0 failed, 0 skipped. A BOM-stripping fix was added after the independent review's LOW finding, with its own regression test "strips a leading UTF-8 byte order mark so the body still parses as JSON".
- Verified live (owner-reported): after the owner's live run, line 118 of the generated document shows `DocSync — Project`.
- Independent review: none yet for this change. Code-review.md is unchanged and does not claim approval for it.
- Not changed: Confluence heading levels (`#`, `##`) in the body are kept as-is. Section boundaries are marker-based, so this is cosmetic and is recorded as a known limitation.
