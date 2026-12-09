# Verification Report — DocSync

Status: **developer verification evidence under the lightweight development exception.** This is not a strict SDLC verification verdict, not a G2 approval, and not a design-review PASS. The architecture v8 design review remains FAIL. Live integration was run by the owner and returned `OK` for all three sources (owner-reported, see the live REST integration note below).

## 1. Automated test execution

| Item | Value |
|---|---|
| Runtime | Windows PowerShell 5.1.26100 |
| Test framework | Pester 6.2.0 (final verified run). Earlier runs used 5.7.1; see the note below the table |
| Command | `powershell -NoProfile -ExecutionPolicy RemoteSigned -Command "Import-Module Pester -MinimumVersion 5.0 -Force; Invoke-Pester -Path .\tests\docsync -Output Minimal -PassThru"` |
| Result | **51 passed, 0 failed, 0 skipped, 0 inconclusive, 0 not run** (28 unit, 23 integration), final verified run |
| Files | `tests/docsync/Units.Tests.ps1` (28 tests), `tests/docsync/Sync.Tests.ps1` (23 tests) |

Test-count history: earlier documents cite 49, 50 and 51. Those figures came from different points in the run and are superseded. The static count of `It` blocks (28 + 23 = 51) matches the final verified run. Earlier 5.7.1 runs remain valid as history.

All external calls use injected mock transports (`New-DocSyncFakeTransport` in `tests/docsync/TestHelpers.ps1`). No network calls are made and no credentials are needed.

Execution policy on this machine is `Restricted`, so the command uses `-ExecutionPolicy RemoteSigned` for that process only. No machine policy was changed.

## 2. Deterministic mocked end-to-end demonstration

Run with a mocked transport and a temporary root, outside the repository. The demonstration script removes its temporary root and environment variables when it finishes.

| Run | Scenario | Exit | Document result | Source outcomes |
|---|---|---|---|---|
| 1 | First sync, all sources OK | 0 | Written | GitHub OK, Jira OK, Confluence OK |
| 2 | Repeat, same source data | 0 | Not rewritten; hash identical to run 1 | All OK |
| 3 | GitHub changed, Jira returns HTTP 500 | 3 | GitHub section updated; Jira section preserved | GitHub OK, Jira FAILED (API_ERROR), Confluence OK |
| 4 | All sources return HTTP 500 | 4 | Unchanged (hash equal) | All FAILED (API_ERROR) |

Additional checks in the demonstration:
- Credential values found in the document or summary: **0**.
- Sample generated document: [project-documentation.example.md](../../../docs/examples/project-documentation.example.md). It was regenerated after the criteria-rendering fix and now lists the 15 acceptance criteria as separate bullets.

The sample is synthetic. It uses mocked data and is not live data.

## 3. Defects found and fixed during verification

| # | Defect | Root cause | Fix | Evidence |
|---|---|---|---|---|
| V-1 | All 15 Jira acceptance criteria rendered as one bullet joined by spaces | `DocSync.Source.Jira.psm1` wrapped the extractor call in `@(...)`. The extractor returns `,(array)`, so the array was nested as one element | Removed the `@()` wrapper at the call site | Sample output inspected; Integration test now counts 15 separate `- AC-` bullets in the Acceptance criteria section |
| V-2 | Redaction did not cover the user name, plain token pair, or encoded Basic value (DR-075) | `Get-DocSyncSecretValues` returned `,(array)`, which nested the array | Returns `[string[]]` directly | Unit test "redacts the user, token, raw pair, encoded pair and Authorization values" |
| V-3 | Pester discovery failed under `Restricted` execution policy | Policy blocks `.ps1` and dot-sourcing | Run with `-ExecutionPolicy Bypass` per process; no machine policy change | Test run output |
| V-4 | Owner live run returned `exitCode 1`, `outputWritten false` with all three sources `OK` | `Write-DocSyncDocument` never created the `output\` directory; `CreateNew` failed with a missing-directory exception, which mapped to `INTERNAL_ERROR` (exit 1) | Directory is created before the write; regression test "creates a missing output directory and writes the document (exit 0)" added (fails before the fix, passes after) | Mocked Pester reproduction, suite re-run 47/47 |
| V-4 | PowerShell 5.1 `File.Replace` with a null backup path threw "The path is not of a legal form" | Null backup argument is not valid on 5.1 | Replacement uses a real `.docsync-replaced` path, removed after verified replace | Integration replacement tests |
| V-5 | Backup of an unrecognized document was deleted after replacement | Early design | Timestamped backup is retained and hash-verified before replacement | Integration: "retains a timestamped backup of an unrecognized existing document after replacing it" |
| V-6 | Backup collisions were not handled safely | Fixed-name backup assumption | Timestamped name with CreateNew; a collision aborts before replacement | Integration: "fails without overwriting anything when the timestamped backup name already exists" |
| V-7 | Config key inconsistency (`jira.key` vs `jira.issueKey`) | Naming drift between architecture TS-17 and code | Standardized on `jira.issueKey` in architecture TS-17, code, example config, README and tests | Grep: no `jira.key` remains in code, config, tests or README |
| V-8 | Redaction over-matched ordinary prose such as "Basic usage" and "Bearer token" (independent review finding 1) | The `Bearer` and `Basic` regex patterns had no minimum token length | Regex-based Bearer and Basic redaction now needs at least 16 token characters; literal-value and `Authorization:` header redaction unchanged | Unit tests "preserves ordinary prose containing Basic or Bearer" and "redacts credential-shaped Bearer and Basic values without literal knowledge"; suite 49 of 49 |

## 4. Acceptance criteria coverage

| AC | Status in this developer verification |
|---|---|
| AC-001 | Covered (Integration + demo run 1) |
| AC-002 | Covered (Unit + Integration) |
| AC-003 | Covered (Unit HTTP mapping + Integration failure tests) |
| AC-004 | Covered (Integration all-source failure tests) |
| AC-005 | Covered (Integration repeat test + demo run 2) |
| AC-006 | Covered (Integration changed-content test) |
| AC-007 | Covered by the 47-test suite |
| AC-008 | Covered (redaction tests + demo credential scan = 0) |
| AC-009 | Covered (Integration; repository description, default branch and README) |
| AC-010 | Covered (Integration; page title and content) |
| AC-011 | Covered by module structure; independent loading exercised by tests (inspection-based, no dedicated test) |
| AC-012 | Covered (Integration partial sync + demo run 3) |
| AC-013 | Covered (Unit default timeout and missing identifier refusal) |
| AC-014 | Covered (Integration; key, summary, status, description, 15 AC bullets; JF-1 and JF-2 in Unit) |
| AC-015 | Covered (Integration summary and credential-missing tests; demo summaries) |

## 5. HTTP and failure-path coverage

| Condition | Test |
|---|---|
| HTTP 401 | Unit: "maps HTTP 401 to AUTH_FAILED" |
| HTTP 403 | Unit: "maps HTTP 403 to AUTH_FAILED"; Integration: Jira 403 reported and run continues |
| HTTP 404 | Unit: "maps HTTP 404 to NOT_FOUND"; Integration: Jira Not Found keeps previous body (exit 3) |
| Timeout | Unit: "maps a transport timeout to TIMEOUT with no status code"; Integration: Confluence timeout reported; Unit: timeout passed to transport |
| Other HTTP error / network failure | Unit: API_ERROR and NETWORK_ERROR mapping |
| Missing credential | Integration: AUTH_CREDENTIAL_MISSING without a GitHub network call |
| Invalid configuration | Integration: exit 2 with no network call |

## 6. Not verified

- **Live REST integration (owner-reported, not observed by the assistant):** In the final owner run, GitHub, Jira and Confluence each returned `OK` with `exitCode` 0 and `outputWritten` false. Two consecutive runs gave the same SHA-256 hash, `41BAE85D84249584DBC3DBD08001C088CA9F16006CEDB0E9F17621CC2DE77CD4`, shown in the owner's terminal. An earlier run with a rejected GitHub token returned `AUTH_FAILED` and exit 3, and the preserved GitHub section was kept, as AC-012 requires. The owner regenerated the GitHub token and re-ran. Line 118 of the generated document shows `DocSync — Project`. Credential variables were cleared by the owner. MCP read-only checks do not prove standalone REST authentication.
- **Generated document (assistant-verified on the owner's file):** 454 lines, LF line endings. Contains `# Project Documentation`, three `docsync:section-begin` and `docsync:section-end` markers (`github`, `jira`, `confluence`), and the Jira `### Acceptance criteria` list with AC-001 through AC-015 (15 bullets). The Jira description and the Confluence section also repeat the requirement text.
- **Independent code review (first review):** verdict CHANGES_REQUESTED with no BLOCKING defects. Finding 1 (redaction over-match of prose such as "Basic usage") is corrected. Other findings remain open in [code-review.md](./code-review.md).
- **Suite after the encoding fix and BOM fix:** 51 passed, 0 failed, 0 skipped on Windows PowerShell 5.1.26100 with Pester 6.2.0. The live output still shows the old mojibake until the owner re-runs a live sync.
- **Suite after the redaction correction (historical, superseded by the final verified run in section 1):** 49 passed, 0 failed, 0 skipped on Windows PowerShell 5.1.26100 with Pester 5.7.1.
- **Focused independent review of the correction:** verdict APPROVE, with no BLOCKING or HIGH defects. A residual MEDIUM remains: prose words of 16 or more letters after `Basic` or `Bearer` are still rewritten. This is fail-safe over-redaction, not a leak, and is recorded as a known limitation. The reviewer did not run Pester.
- **Credential-pattern scan of committable files (names and counts only):** the only `ghp_` match is the synthetic fixture in `tests/docsync/Units.Tests.ps1`. The example config and sample document contain no credential values and no `[REDACTED]` artifacts.
- **Confluence endpoint prefix** `/wiki/api/v2` (OQ-002 / DR-044) and the GitHub Bearer header format (DR-059) are confirmed by the owner's live run (all three sources `OK`).
- **PowerShell 5.1 transport error mapping** against live hosts is unverified.
- **Dedicated Jira acceptance-criteria field name** (OQ-001) is unresolved. The configured field is supported when set; otherwise the heading rule applies.

Live integration requires the user's own credentials. See the live-integration section in [README.md](../../../src/docsync/README.md).

## 7. Governance disclosure

- Strict framework state is unchanged: run-state records architecture v5, and the design review for architecture v8 is FAIL (7 revisions against cap 2). No cap change was made.
- No edits were made to run-state.json or approvals.json. No hashes were confirmed and no stamping was run.
- No PASS verdict or G2 approval is claimed.
- Nothing has been committed or pushed.

## 8. Output document content-quality review

Scope: `output\project-documentation.md`, generated by the owner's live run (git-ignored). Checked by reading the file and by pattern search. The file was not regenerated and no network call was made.

| Check | Result | Evidence |
|---|---|---|
| Structure: title, three section markers (github, jira, confluence) in fixed order | Pass | `# Project Documentation` and the section markers appear once each |
| Encoding: UTF-8 text renders correctly | Pass | Titles show "DocSync — ..." with real em dashes |
| No credentials or redaction artifacts | Pass | Pattern search for `ghp_`, `github_pat_`, `ATATT`, `Bearer `, `Basic <token>`, `REDACTED`, `password` and `secret` found no matches |
| Missing optional field shown as Not Available | Pass | GitHub description reads "Not Available". `gh api` confirms the repository description is empty |
| Default branch, README, Jira summary, status and acceptance criteria present | Pass | Default branch `main`; status `To Do`; acceptance-criteria list AC-001 to AC-015 |
| No run-specific values added by DocSync | Pass | The only dates are source dates (2026-11-28) from KAN-4 and the Confluence page |
| Deterministic repeat | Pass (owner-reported) | Two live runs gave the same SHA-256 hash (section 6) |

Quality observations. None is a DocSync defect, and none was changed:

1. **Repeated requirement text.** AC-001 to AC-015 appear twice in the Jira section: under `### Acceptance criteria` and again inside `### Description`. They appear a third time in the Confluence section. Each DocSync section marker appears once, so no DocSync section is duplicated. The repetition comes from source content. Removing it would need a design decision, so it is recorded as a known limitation.
2. **Heading levels.** The README and Confluence content keep their `#` and `##` headings, which flattens the outline. This is already listed in the PR known limitations.
3. **Length.** About 455 lines, mostly source text. This is expected for a synchronized copy.
