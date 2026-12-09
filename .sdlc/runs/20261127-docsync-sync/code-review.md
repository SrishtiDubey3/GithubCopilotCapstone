# Code Review — DocSync

Status: **independent code review (foreground, built-in `code-review` agent) under the lightweight development exception.** Verdict returned by the reviewer: **CHANGES_REQUESTED**, with **no BLOCKING defects**. This is not a strict SDLC approval and not a G2 or design-review PASS. The architecture v8 design review remains FAIL.

## Independent review result

The reviewer ran read-only, without subagents, and had no shell. It did not run Pester, so the test results in [verification-report.md](./verification-report.md) come from the separate run recorded there. The reviewer created `review-notes-scratch.txt` in this run folder by mistake; the developer deleted that file.

| # | Severity | Finding | Developer verification | Disposition |
|---|---|---|---|---|
| 1 | MEDIUM | Redaction over-matches ordinary prose. The `Bearer` and `Basic` patterns in `DocSync.Sanitize.psm1` (about lines 50–51) rewrite words such as "Basic usage" and "Bearer token". | **Reproduced.** `Remove-DocSyncSecrets` changed `Basic usage and Bearer token guide` to `Basic [REDACTED] and Bearer [REDACTED] guide`. This is fail-safe (over-redaction, no leak) but alters document content on each run. **Corrected** in the redaction step. `Bearer` and `Basic` regex patterns now need at least 16 token characters. Tests added for prose pass-through and credential-shaped redaction. Re-reviewed: APPROVE (see below). Residual MEDIUM: prose words of 16 or more letters after `Basic`/`Bearer` are still rewritten (fail-safe, no leak). Recorded as a known limitation. |
| 2 | MEDIUM (conditional) | `DocSync.ExistingDocument.psm1` splits on `` `n `` only. A CRLF file would fail the `# Project Documentation` check and be classed Invalid. | **Not reproduced in the live output.** `output\project-documentation.md` contains 0 CR and 454 LF bytes. The app writes LF only. The issue arises only if the file is converted to CRLF, for example by a Git `autocrlf` checkout of a tracked copy. The output is git-ignored. | Open, low practical risk. Proposed fix: strip a trailing `\r` before the header checks, plus a CRLF classification test. Awaiting authorization. |
| 3 | LOW | The unhandled-exception fallback summary in `DocSync.ps1` (about line 20) emits `"sources":{}`. The normal path always emits `github`, `jira` and `confluence`. | Confirmed by reading. Not executed. | Open. Proposed fix: emit three `NOT_ATTEMPTED` entries in the fallback. |
| 4 | LOW | If post-replace SHA-256 verification fails in `Write-DocSyncDocument`, the original sits in `.docsync-replaced` and the target holds unverified content. No data is lost. | Confirmed by reading. Not executed. | Open. Proposed fix: restore the original from the replaced path, then exit 1. |
| 5 | LOW | Test coverage gaps: reparse-point refusal, timeout bounds, exit 2 on tmp or replaced collisions, corrupt backup, strict UTF-8 failure, separate GitHub and Confluence 401 paths, and redaction over-match. | Suite has 51 tests in the final verified run. These gaps are not covered by the current suite. | Open. Add the highest-priority cases (collision exit 2, CRLF, redaction pass-through) if authorized. |

Reviewer's stated rationale for CHANGES_REQUESTED: finding 1 is a verified correctness defect that alters document content on every run. Finding 2 needs confirmation and a test before it can be ruled out.

Additional observation (developer, not a reviewer finding): the Jira KAN-4 description is reproduced in the `### Description` subsection of the Jira section, so AC-001 to AC-015 appear twice in the generated document (once under `### Acceptance criteria` and again in the description). The Confluence section also repeats the requirement text. This is faithful source content, not a DocSync defect, but reviewers should be aware of it.

Scope: `src/docsync/`, `tests/docsync/`, `docsync.config.example.json`, `docs/examples/project-documentation.example.md`, `.gitignore` (DocSync and traceability lines).

## Focused re-review of the redaction correction

- Scope: `Remove-DocSyncSecrets` in `src/docsync/modules/DocSync.Sanitize.psm1` and the two DR-075 tests in `tests/docsync/Units.Tests.ps1`.
- Reviewer: independent foreground `code-review` agent, read-only, no subagents, no shell. It did not run Pester.
- Verdict: **APPROVE**. No BLOCKING or HIGH defects.
- Confirmed: realistic GitHub tokens (`ghp_`, `github_pat_`, 40-hex), encoded Atlassian `user:token` pairs and `Authorization` headers stay redacted. Literal-value redaction is unchanged. The prose pass-through test would fail on the previous unbounded pattern. PowerShell 5.1 issues: none found.
- Residual MEDIUM (known limitation): a prose word of 16 or more letters after `Basic` or `Bearer` (for example "Basic internationalization") is still rewritten. Distinguishing prose from tokens without a credential prefix or padding is heuristic. Fixing it would need a separate decision.
- Residual LOW: a Bearer or Basic value under 16 characters that is not a configured literal and is not in a quoted `Authorization` header is not caught by the regex. Realistic tokens are longer, so practical exposure is small.
- The second test ("redacts credential-shaped Bearer and Basic values") passes on both the old and new patterns. It guards behaviour but does not test the new threshold boundary.

## Review areas

| Area | Result | Notes |
|---|---|---|
| Correctness | Fixed 1 blocking defect | Jira acceptance criteria collapsed into one bullet (V-1 in [verification-report.md](./verification-report.md)). Fixed at the call site; stronger assertion added. |
| Security: credentials | Fixed 1 defect | Redaction missed user name, plain pair and encoded Basic values (V-2). Fixed; DR-075 unit test added. |
| Security: credential storage | Pass | Credentials come only from `DOCSYNC_*` environment variables. Config refuses credential-like keys. Demo scan found 0 credential values in the document or summary. |
| Security: output path | Pass | Output path is fixed to `output\project-documentation.md` under the repository root. Other paths refused. |
| Security: URL construction | Pass with limits | Jira keys and Confluence page IDs are validated before requests (refused if they contain path characters). Live endpoint prefixes remain unverified (OQ-002). |
| Error handling | Pass | Failures map to sanitized categories (AUTH_FAILED, NOT_FOUND, TIMEOUT, API_ERROR, NETWORK_ERROR, AUTH_CREDENTIAL_MISSING). Exit codes 0, 1, 2, 3, 4. |
| Data loss | Pass | Original document kept on all-source failure, backup failure, collision and write failure. Unrecognized documents keep a verified timestamped backup. |
| Test coverage | 51 tests (final verified run) | Covers AC-001 to AC-015 and the HTTP status and timeout paths. Live behaviour is not covered (no network by design). |
| Dependency safety | Pass | No third-party runtime modules. Pester (5.x or 6.x) is test-only; the final run used 6.2.0. |
| DRY (duplication) | Pass with 2 LOW maintainability items | No divergent duplicated behaviour. Repeated failure-result and "Not Available" boilerplate is documented in the DRY review section and not refactored. |
| Maintainability | Pass | Modules split by responsibility (config, credentials, HTTP, sources, text, document, output, summary, sync). |
| Code clarity | Pass | Comments are limited to non-obvious points. |

## PowerShell-specific observations

- `return ,(...)` nests arrays. Two defects came from this (V-1, V-2). Remaining call sites were checked: no `@(Get-DocSync...)` wrapper remains around functions that return `,(array)`.
- PowerShell 5.1 `File.Replace` with a null backup path fails. The code uses a real `.docsync-replaced` path (V-4).

## DRY review

Scope: all modules under `src/docsync/modules/`, read directly by the developer. No code changed, so no tests were re-run for this review.

| # | Severity | Finding | Evidence | Disposition |
|---|---|---|---|---|
| D-1 | LOW | Failure-result construction is repeated. The `New-DocSyncSourceResult -Ok $false` call pattern appears 17 times across the GitHub, Jira, Confluence and Sync modules. | `DocSync.Source.GitHub.psm1` lines 62 to 89; `DocSync.Source.Jira.psm1` lines 21 to 50; `DocSync.Source.Confluence.psm1` lines 21 to 30; `DocSync.Sync.psm1` lines 43 to 53 | Not changed. A failure helper would remove the repetition. It is optional and would need a test re-run. |
| D-2 | LOW | The "Not Available" fallback is repeated: nine inline occurrences in the source adapters, plus one in `Format-DocSyncBody`. | GitHub lines 94, 95, 99; Jira lines 63, 64, 69, 77; Confluence lines 37, 39; `DocSync.Document.psm1` line 24 | Not changed. All occurrences produce the same placeholder, and tests cover it. Consolidation is optional. |
| D-3 | INFO | The HTTP path is not duplicated. Status mapping, JSON parsing and category mapping exist only in `Invoke-DocSyncRequest`. The two result constructors (`New-DocSyncSourceResult`, `New-DocSyncResult`) have different shapes by design. | `DocSync.Http.psm1` lines 66 to 100 | No action. |

Conclusion: no BLOCKING or HIGH duplication defect. The repetition is boilerplate with no divergent behaviour. Refactoring is optional and was not performed.

## Open items (non-blocking for development)

1. Live verification of REST authentication and endpoint paths (OQ-002, DR-059, OQ-001).
2. Reviewer may wish to confirm that `.docsync-replaced` and `.docsync-tmp` leftovers from a crash are handled acceptably. They are preflight collisions and need manual cleanup.
3. Backups of unrecognized documents accumulate until the user deletes them, by design (see the README).

## Blocking findings

The first independent reviewer found no BLOCKING defects. Finding 1 is corrected and was re-reviewed with APPROVE and no BLOCKING or HIGH defects. Findings 2 to 5 remain open and are recorded as known limitations; they need separate authorization before any change. Developer defects V-1 and V-2 were fixed earlier. The latest suite run is 51 of 51 (see [verification-report.md](./verification-report.md), section 1). The DRY review is recorded above.
