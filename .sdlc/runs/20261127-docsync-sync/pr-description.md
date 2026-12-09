# Pull Request Description — DocSync

> **Status: lightweight development exception.** This PR is prepared for review under the documented lightweight workflow. It is not a design review PASS, not G2 approval, and not completion of the strict SDLC run. Architecture v8 design review is FAIL and is preserved in history. Live integration against GitHub, Jira and Confluence was run by the owner and returned `OK` for all three sources (owner-reported; see verification-report.md).

## Summary

DocSync synchronizes information from a GitHub repository, a Jira issue (KAN-4) and a Confluence page into one deterministic `project-documentation.md`. It is written in Windows PowerShell 5.1 and uses REST APIs, JSON configuration and Markdown output. Credentials come only from environment variables.

## Implemented features

- JSON configuration validation with a mandatory output path (`output/project-documentation.md`).
- Environment-variable credential handling (`DOCSYNC_GITHUB_TOKEN`, `DOCSYNC_ATLASSIAN_USER`, `DOCSYNC_ATLASSIAN_API_TOKEN`) and redaction of all derived values.
- GitHub repository metadata and README retrieval. A confirmed-absent README is shown as Not Available.
- Jira issue retrieval with key, summary, status, description and acceptance criteria. Criteria come from the configured dedicated field or from the heading rule.
- Confluence page title and storage-format body retrieval.
- Deterministic Markdown generation. Repeated runs produce identical content.
- Partial synchronization that keeps previously retrieved sections when a source fails.
- All-source failure leaves the existing document untouched.
- Timestamped, hash-verified backup of unrecognized existing documents, kept after replacement.
- Sanitized JSON summary with per-source outcome and category.
- CLI entry point with exit codes 0, 1, 2, 3 and 4.

## Changes Made

- `src/docsync/` — DocSync modules, CLI (`DocSync.ps1`), module loader and README.
- `tests/docsync/` — Pester unit and integration tests, helpers and mocked Jira fixtures.
- `docsync.config.example.json` — credential-free example configuration.
- `docs/examples/project-documentation.example.md` — sample output from the mocked demo.
- `.gitignore` — DocSync output and local config exclusions, plus a narrow re-include for the sanitized `traceability.md` under run folders.
- `.sdlc/runs/20261127-docsync-sync/` — implementation log, code review, verification report, traceability, PR description. Architecture TS-17 changed `jira.key` to `jira.issueKey`.

Not changed: approved requirements, `run-state.json`, `approvals.json`, `design-review.md` and historical evidence.

## Test Evidence

- Command: `Invoke-Pester -Path .\tests\docsync` (Windows PowerShell 5.1.26100, Pester 6.2.0 after `Import-Module Pester -MinimumVersion 5.0`, `-ExecutionPolicy RemoteSigned`, process scope).
- Result: **51 passed, 0 failed, 0 skipped** (28 unit, 23 integration). The count includes the new encoding and BOM regression tests.
- Mocked demo (4 runs): exit 0 written; exit 0 with identical hash; exit 3 partial with Jira preserved; exit 4 all-failed with document unchanged. Zero credential matches in the document or summary.

Full evidence: [verification-report.md](./verification-report.md).

## Requirements coverage

Full matrix: [traceability.md](./traceability.md). It covers FR-001 to FR-008, NFR-001 to NFR-004 and AC-001 to AC-015.

## Known limitations

- Live REST authentication and endpoints were confirmed by the owner's run (owner-reported). MCP reads alone do not prove standalone REST authentication (OQ-001, OQ-002/DR-044, DR-059).
- The Confluence REST path prefix was confirmed by the owner's live run (owner-reported). Standalone REST auth is also covered by that run, not by MCP reads.
- Design review is FAIL (7 revisions against cap 2). No PASS is claimed.
- `run-state.json` records architecture v5 while the document is v8. Not modified.
- Independent code review (foreground `code-review` agent) returned **CHANGES_REQUESTED with no BLOCKING defects** on the first pass. Its MEDIUM redaction over-match of prose such as "Basic usage" is corrected. A focused independent re-review of that correction returned **APPROVE** with no BLOCKING or HIGH defects. Open items: a residual fail-safe MEDIUM (prose words of 16 or more letters after `Basic`/`Bearer` are still redacted), MEDIUM conditional CRLF classification (not reproduced in the LF output), and LOW items on the fallback summary schema, post-replace verification restore and test gaps. See [code-review.md](./code-review.md). These are not fixed and await authorization.
- The Confluence body keeps the source page's heading levels (`#`, `##`), so headings inside that section are not nested under the document structure. Section boundaries are marker-based, so parsing and preservation are unaffected.
- Generated output repeats source text: the Jira acceptance criteria AC-001 to AC-015 appear under both "Acceptance criteria" and "Description", and again in the Confluence section. This comes from the source content and is not a DocSync defect. Removing it would need a design decision.
- DRY review (LOW, not refactored): 17 repeated failure-result constructions and 9 inline "Not Available" fallbacks across the source adapters. There is no divergent behaviour. See [code-review.md](./code-review.md), section "DRY review".
- Backups of unrecognized documents accumulate until the user removes them.

## Reviewer checklist

- [ ] Lightweight workflow disclosure is accepted, and no PASS or G2 approval is inferred.
- [ ] `Invoke-Pester -Path .\tests\docsync` passes locally (51 of 51).
- [ ] No credentials in the diff: `git diff --cached` and the example config are reviewed.
- [ ] `output/`, `docsync.config.json`, `.sdlc/runs/**/approvals.json` and `run-state.json` are not staged.
- [ ] `traceability.md` is tracked and contains no raw payloads.
- [ ] Backup and original-document preservation behaviour matches the README.
- [x] Live integration was run by the owner with their own credentials (all three sources `OK`; repeated sync hash unchanged).
- [ ] Modified `.github/agents/*.md` and `scripts/sdlc/sdlc-common.psm1` (from earlier lightweight-workflow phases) are reviewed separately.

## Changelog

- **Unreleased — 0.1.0 (development):**
  - Added DocSync PowerShell 5.1 application: configuration, credentials, GitHub, Jira and Confluence retrieval, deterministic Markdown, partial sync, safe writes with backup, sanitized summary, CLI.
  - Added 51 Pester tests with mocked API responses.
  - Fixed: Confluence and GitHub response bodies are decoded as UTF-8 on Windows PowerShell 5.1, so em dashes and other non-ASCII text are no longer corrupted (`ConvertTo-DocSyncResponseText`).
  - Fixed: Bearer and Basic redaction no longer rewrites ordinary prose such as "Basic usage" (16-character minimum for regex-matched values; literal and `Authorization:` redaction unchanged).
  - Fixed: the output directory is now created when missing (live run exit 1 with all sources `OK`).
  - Added README, example configuration and sample output.
  - Fixed Jira acceptance-criteria rendering (single bullet defect) and secret redaction of Atlassian user, token and Basic values.
  - Standardized configuration on `jira.issueKey`.
  - Added `.gitignore` re-include for `traceability.md`.
