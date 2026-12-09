# Requirements Traceability Matrix — DocSync

Status: developer traceability under the **lightweight development exception**. This is not a strict SDLC G2 approval, not a design review PASS, and not a verification verdict. The design review for architecture v8 remains FAIL.

Test evidence: 50 of 50 Pester tests passed on Windows PowerShell 5.1.26100 with Pester 6.2.0 after the encoding fix (see [verification-report.md](./verification-report.md)). Live evidence is owner-reported only (GitHub, Jira and Confluence OK; repeated run unchanged). The generated document contains AC-001 to AC-015 in the Jira acceptance-criteria section. The first independent code review requested changes with no blocking defects; the redaction over-match it found was corrected and re-reviewed with APPROVE (see [code-review.md](./code-review.md)).

Legend: **Unit** = `tests/docsync/Units.Tests.ps1`, **Integration** = `tests/docsync/Sync.Tests.ps1` (runs the orchestrator with mocked transports).

## Functional requirements

| Req | Summary | Component(s) | Test(s) |
|---|---|---|---|
| FR-001 | Accept configuration for GitHub repo, Jira issue, Confluence page | `DocSync.Config.psm1` | Unit: "loads a valid configuration", "refuses a configuration that omits a mandatory source identifier", "refuses a Jira issue key that is not in the approved format", "refuses a Confluence page ID that contains path characters" |
| FR-002 | GitHub repository metadata and README | `DocSync.Source.GitHub.psm1` | Integration: "includes the GitHub repository, description, default branch and README (AC-009)"; Unit: README whitespace and invalid base64 cases |
| FR-003 | Jira key, summary, description, status, acceptance criteria | `DocSync.Source.Jira.psm1`, `DocSync.Text.psm1` | Integration: "includes the Jira key, summary, status, description and acceptance criteria (AC-014)"; Unit: JF-1, JF-2 extraction tests |
| FR-004 | Confluence page title and content | `DocSync.Source.Confluence.psm1` | Integration: "includes the Confluence page title and documentation content (AC-010)" |
| FR-005 | Consolidated Markdown `project-documentation.md` | `DocSync.Document.psm1`, `DocSync.Output.psm1` | Integration: "writes the full document and exits 0 when all sources succeed" |
| FR-006 | Repeated sync updates without duplication | `DocSync.Output.psm1` | Integration: "does not rewrite unchanged content on a repeated run", "rewrites the document when source content changes" |
| FR-007 | Graceful handling of unavailable sources, missing fields, auth, not found, API failures | `DocSync.Http.psm1`, `DocSync.Sync.psm1` | Unit: HTTP mapping tests (401, 403, 404, timeout, 500, network); Integration: "exits 3 and keeps the previous Jira body when Jira returns Not Found", "reports HTTP 403 from Jira as AUTH_FAILED and keeps the run going", "reports a Confluence transport timeout as TIMEOUT and keeps the other sources" |
| FR-008 | Summary of successful and unsuccessful retrievals | `DocSync.Summary.psm1`, `DocSync.Sync.psm1` | Integration: "updates the successful source and keeps the previous content of a failed source (AC-012)", "exits 4 and leaves an existing document untouched when every source fails" |

## Non-functional requirements

| Req | Summary | Component(s) | Test(s) |
|---|---|---|---|
| NFR-001 | Credentials from environment, never logged or committed | `DocSync.Credentials.psm1`, `DocSync.Sanitize.psm1`, `.gitignore` | Unit: "redacts the user, token, raw pair, encoded pair and Authorization values"; Integration: "does not surface a credential echoed in a failing response body (redaction)", "never writes credential values into the document, summary or notices" |
| NFR-002 | Separate integration, rendering and sync logic | All `src/docsync/modules/*.psm1` | Structural; each module is loaded independently by `TestHelpers.ps1` and exercised by the Unit and Integration suites |
| NFR-003 | Deterministic tests with mocked APIs | `tests/docsync/TestHelpers.ps1` (`New-DocSyncFakeTransport`) | All 49 tests use injected transports; no network calls |
| NFR-004 | Identical content on repeated sync | `DocSync.Output.psm1` | Integration: "does not rewrite unchanged content on a repeated run"; demo run 2 hash-identical |

## Acceptance criteria

| AC | Summary | Test(s) and evidence |
|---|---|---|
| AC-001 | Document with GitHub, Jira, Confluence sections | Integration: "writes the full document and exits 0 when all sources succeed"; "creates a missing output directory and writes the document (exit 0)"; demo run 1 sample |
| AC-002 | Missing optional fields marked Not Available | Unit: "renders an empty Confluence body as Not Available", "treats a decodable README with whitespace-only content as Not Available"; Integration: "treats a README 404 with an empty root listing as optional and Not Available" |
| AC-003 | Per-source auth, not-found, timeout and API failures reported; good data preserved | Unit: HTTP mapping tests; Integration: "exits 3 and keeps the previous Jira body when Jira returns Not Found", "reports HTTP 403 from Jira as AUTH_FAILED and keeps the run going" |
| AC-004 | All sources fail → report failure, do not overwrite valid document | Integration: "exits 4 and leaves an existing document untouched when every source fails", "exits 4 without creating a document when every source fails on a first run" |
| AC-005 | Repeated sync with unchanged input: no duplicates, content unchanged | Integration: "does not rewrite unchanged content on a repeated run"; demo run 2 |
| AC-006 | Changed source content updates the document | Integration: "rewrites the document when source content changes" |
| AC-007 | Tests cover success, missing fields, API failures, repeated sync, changed content | Coverage of the above Integration and Unit tests (47 total) |
| AC-008 | No credentials in document, logs or committed files | Unit DR-075 test; Unit prose pass-through and credential-shaped Bearer/Basic tests; Integration redaction and "never writes credential values" tests; demo credential scan = 0 matches; `git add --dry-run` review (see verification-report.md) |
| AC-009 | GitHub description, default branch, README | Integration: "includes the GitHub repository, description, default branch and README (AC-009)" |
| AC-010 | Confluence page title and content | Integration: "includes the Confluence page title and documentation content (AC-010)" |
| AC-011 | Separate, independently testable components | Module split (`src/docsync/modules/`); Unit tests import individual modules through `TestHelpers.ps1` |
| AC-012 | Partial failure: update successful sources, keep prior content of failed ones, report category | Integration: "updates the successful source and keeps the previous content of a failed source (AC-012)", "uses Source unavailable for a failed source when no valid existing document exists"; demo run 3 |
| AC-013 | Valid credential-free config; timeout defaults to 30; invalid config refused before any request | Unit: "defaults the HTTP timeout to 30 seconds when it is omitted (AC-013)", "refuses a configuration that omits a mandatory source identifier (AC-013)"; Integration: "exits 2 without any network call for an invalid configuration" |
| AC-014 | Jira key, summary, description, status, acceptance criteria; missing fields Not Available | Integration: "includes the Jira key, summary, status, description and acceptance criteria (AC-014)" (asserts 15 separate AC bullets inside the Acceptance criteria section); Unit: JF-1 and JF-2 |
| AC-015 | Per-source summary with sanitized categories, no credentials | Integration: "reports AUTH_CREDENTIAL_MISSING without a GitHub network call when the token is absent", "never writes credential values into the document, summary or notices"; demo summaries |

## Backup and output requirements (lightweight decisions, not new requirements)

| Item | Implementation | Test(s) |
|---|---|---|
| Backup retention after replacing an unrecognized document | Timestamped `<target>.<yyyyMMdd-HHmmssfff>.docsync-backup`, created with CreateNew and hash-verified before replacement; kept afterwards | Integration: "retains a timestamped backup of an unrecognized existing document after replacing it" |
| Backup collision | A name collision throws before replacement; original preserved | Integration: "fails without overwriting anything when the timestamped backup name already exists" |
| Fixed-name backup file present | Not a preflight collision; left untouched | Integration: "does not block a run on a fixed-name backup file and leaves that file untouched" |
| Output path fixed to `output\project-documentation.md` | Refused otherwise | Unit: "refuses an output path other than output\project-documentation.md" |
| Config key for Jira issue | `jira.issueKey` (aligned in code, config example, README, architecture TS-17) | Unit config tests |

## Gaps and limits

- Live REST authentication and endpoint paths (including the Confluence `/wiki/api/v2` prefix, OQ-002 / DR-044) were confirmed by the owner's live run (owner-reported). See [verification-report.md](./verification-report.md).
- OQ-001 (dedicated Jira acceptance-criteria field name) is still open. The dedicated field is supported if configured; the heading rule is the default.
- DR-059 (GitHub Bearer header format) was confirmed by the owner's live run (owner-reported).
