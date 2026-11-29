---
artifact: architecture
run_id: "20261127-docsync-sync"
version: 8
depends_on:
  - artifact: requirements
    version: 1
    content_sha256: "2e446d9d1dd7c6870a66d72a4d6612ced91b5b35b8d943504e8bc820c81eaab4"
generated_by: architecture-agent
content_sha256: ""
status: DRAFT
supersedes: "history/architecture.v7.md"
---

# DocSync Architecture (v8, concise high-level design)

## 1. Scope and assumptions

DocSync is a PowerShell 5.1 command-line tool. It reads one GitHub repository, one Jira project issue (KAN-4 for the capstone), and one Confluence page, then writes a deterministic Markdown document. The tool is read-only toward all three sources.

Traceability to approved requirements v1 (FR-001 to FR-008, NFR-001 to NFR-004, AC-001 to AC-015) is in section 7.

### 1.1 Assumptions

| ID | Assumption | Verification |
|----|-----------|--------------|
| ASM-001 | Windows PowerShell 5.1 and Pester 5.x are installed by the human operator. | Environment check |
| ASM-002 | GitHub REST and Jira Cloud REST v2 are reachable over HTTPS. Jira uses Basic auth (email and API token). GitHub uses a Bearer token (SEC-9). | Live check, human credentials (DR-059 for the GitHub header) |
| ASM-003 | The Confluence Cloud REST v2 page endpoint is `<site>/wiki/api/v2/pages/<id>`. | Live check, see DR-044 resolution |
| ASM-004 | Tests use mocked responses. No live call is needed to pass automated tests. | Test design |
| ASM-005 | The operator runs the tool locally. No scheduled or hosted runs. | Scope |
| ASM-006 | The output file name is `project-documentation.md` (FR-005). The configured output path is mandatory and names the file (DD-2). | FR-005, Q-008 |
| ASM-007 | The KAN-4 description places acceptance criteria under bold headings: `**Acceptance criteria:**` (AC-001 to AC-008) and two `**Additional acceptance criteria (...)**` headings (AC-009 to AC-015), each followed by `* AC-nnn:` bullets. Confirmed by a read-only MCP read in this session. No dedicated AC custom field was seen; whether one exists is UNVERIFIED (OQ-001). | MCP read done; REST field check needs human credentials |
| ASM-008 | Jira REST v2 returns `description` as Jira wiki markup (`*label*`, `h3.`, `* item`). The MCP read returned the Markdown rendering (`**label**`). DD-7 accepts both. | UNVERIFIED for raw REST; fixtures cover both forms (7.1) |
| ASM-009 | Confluence page body is requested in a documented storage form and converted to plain text by the DD-7 normalizer. | Design decision DD-7 |
| ASM-010 | MCP authentication does not prove standalone REST authentication. Standalone calls use Basic auth (Jira, Confluence) and a Bearer token (GitHub), per SEC-9. | UNVERIFIED until a human-run read-only check |

### 1.2 Risks

| ID | Risk | Mitigation |
|----|------|-----------|
| RSK-001 | Credential leakage in logs, output, errors or the summary. | Env-only credentials, redaction in one function, tests TS-11 (section 7.2). |
| RSK-002 | Data loss when overwriting an existing document. | Verified backup, temp file, no-overwrite of temp or backup (section 6). |
| RSK-003 | Unsafe input (path traversal, SSRF via redirects, malformed URLs). | Strict validation, no redirects, HTTPS-only base URLs (section 4). |
| RSK-004 | External API contract drift. | Mapping in section 6.2, live check before release. |

### 1.3 Open questions

| ID | Question | Status |
|----|----------|--------|
| OQ-001 | Is a dedicated Jira AC custom field used in the real project? | Open, needs human credentials (ASM-007). Code reads a configured field first if set, else the heading rule. |
| OQ-002 | Confluence base URL convention: site root (`https://<site>.atlassian.net`) or `/wiki`. | Resolved by DD-3 (site-root base URL, app adds `/wiki`). Live check still required. |

## 2. Design decisions

Each decision is stated once here. Other sections refer to these IDs rather than repeating the rule.

| ID | Decision |
|----|----------|
| DD-1 | This document specifies the product only. Execution workflow and governance are in `docs/lightweight-sdlc-workflow.md`. |
| DD-2 | `output.path` is mandatory. It resolves under `output/` relative to the repo root, and its file name must be `project-documentation.md` (FR-005, ASM-006). Example: `output/project-documentation.md`. Q-008 (configurable path) is met by the configurable directory under `output/`. |
| DD-3 | Base URLs are site roots: `https://` host only, no path, query, fragment or userinfo. The Confluence client appends `/wiki/api/v2`. GitHub uses `https://api.github.com` by default and Jira uses `<site>/rest/api/2`. Redirects are never followed. |
| DD-4 | Jira AC resolution is a single ordered rule (section 6.4) used everywhere. Null, absent, or whitespace-only values fall through to the next step. Nothing else produces a different outcome. |
| DD-5 | After DD-7 normalization, a line is an AC heading when, with leading `#`, `*`, `_` and spaces removed and trailing `*`, `_`, `:` and spaces removed, the text matches `^(Acceptance criteria\|Additional acceptance criteria)( \([^()]*\))?$` (case-insensitive). Matches include `**Acceptance criteria:**`, `## Acceptance criteria`, `**Additional acceptance criteria (...)**` (any parenthetical suffix without nested parentheses) and wiki `h3. Acceptance criteria`. A list line (`- `) never matches. |
| DD-6 | README is optional (Q-004). After a successful repository GET, `GET /repos/{owner}/{repo}/readme` is called. A 200 response with a non-empty, decodable `content` is the README. A 200 response whose decoded `content` is empty or whitespace is genuinely empty optional content and gives "Not Available" (DR-071). A 200 response with no `content` member, undecodable base64 or non-JSON is UNUSABLE_RESPONSE. A 404 counts as confirmed absence only when `GET /repos/{owner}/{repo}/contents` (repository root) returns a 200 JSON array with no entry whose name matches `^readme(\.[a-z0-9]+)?$` (case-insensitive). Confirmed absence gives "Not Available" (DR-077: optional under Q-004). An unconfirmed 404 (the root listing shows a README entry) is GitHub FAILED NOT_FOUND. If the root listing itself fails (any non-200 or non-array result), the README outcome is GitHub FAILED with the listing's sanitized category (DR-072). Every other README failure (401, 403, timeout, other 4xx or 5xx, transport error, 3xx) keeps its own category and fails GitHub (AC-003). This replaces DR-030 Option B, which treated every README 404 as a failure. |
| DD-7 | Jira `description` (wiki markup or Markdown) and Confluence body pass through one bounded normalizer, in this order: (1) remove script, style and macro blocks; (2) strip HTML and Confluence storage tags, turning block-level tags into line breaks; (3) convert Jira markup: `hN. text` to `#` heading line, `* item` or `- item` to `- item` list line, `*text*` to `**text**`; Markdown `**text**` is unchanged; (4) remove all other markup, keeping text; (5) LF line endings; (6) cap at 20,000 characters. Heading and list lines survive step 3, so DD-5 and 6.4 can find section boundaries. |
| DD-8 | An unrecognized existing output file is replaced only after a verified backup, and only when at least one source succeeded (DR-031 Option 2, kept). |
| DD-9 | A configured dedicated Jira AC field is read first, then the heading rule (DR-032 Option A, kept). |
| DD-10 | Exit codes: 0 SUCCESS, 3 PARTIAL, 4 FAILED (output unchanged), 2 REFUSED (invalid config, unsafe output path, or a temp or backup name that already exists, all found in preflight before any network call), 1 ERROR (write or internal, including a temp or backup collision that appears after preflight). A missing source credential is a per-source FAILED AUTH_CREDENTIAL_MISSING and is never REFUSED. |

## 3. Components

| ID | Component | Module or file | Responsibility |
|----|-----------|---------------|----------------|
| ARCH-001 | Entry point | `src/docsync/DocSync.ps1` | Parse parameters, call the pipeline, map result to exit code. |
| ARCH-002 | Config | `DocSync.Config.psm1` | Load and validate config JSON (section 6.5). |
| ARCH-003 | Credentials | `DocSync.Credentials.psm1` | Read env vars, build auth headers (SEC-9) in memory, redact values. |
| ARCH-004 | HTTP | `DocSync.Http.psm1` | Single seam `Invoke-DocSyncTransport` (wraps `Invoke-WebRequest`), GET only, timeouts, no redirects. Maps to failure categories. |
| ARCH-005 | GitHub source | `DocSync.Source.GitHub.psm1` | Repo metadata (description, default branch) and README (optional, DD-6). |
| ARCH-006 | Jira source | `DocSync.Source.Jira.psm1` | Issue fields, acceptance criteria resolution (DD-4, DD-5, DD-9). |
| ARCH-007 | Confluence source | `DocSync.Source.Confluence.psm1` | Page by ID: `GET <site>/wiki/api/v2/pages/<id>?body-format=storage`. Body normalized (DD-3, DD-7). |
| ARCH-008 | Normalization | `DocSync.Sanitize.psm1` | Shared text normalizer, redaction, Markdown escaping. |
| ARCH-009 | Document | `DocSync.Document.psm1` | Deterministic Markdown rendering with markers and fixed section order. |
| ARCH-010 | Existing document | `DocSync.ExistingDocument.psm1` | Detect markers, read section blocks, classify target as Valid, Invalid or Missing. |
| ARCH-011 | Sync | `DocSync.Sync.psm1` | Orchestrate sources, partial merge, decide write or no-write. Passes `AllSourcesSucceeded` to the writer. |
| ARCH-012 | Output | `DocSync.Output.psm1` | Safe write (section 6.6): temp file, verified backup, rename, cleanup. Signature `Write-DocSyncOutput -Path -Content -Mode -AllSourcesSucceeded`. |
| ARCH-013 | Summary | `DocSync.Summary.psm1` | Sanitized JSON summary on stdout (6.8) and exit classification. |
| ARCH-014 | Preflight | `DocSync.Preflight.psm1` | Config, output path, identifier (SEC-5, SEC-6, SEC-10) and temp and backup name collision (6.6) checks before any URL is built or network call is made. Credential presence is not preflighted (DD-10). |

Tests: `tests/docsync/unit` (one module each) and `tests/docsync/integration` (pipeline with mocked transport). Shared fixtures in `tests/docsync/fixtures`.

## 4. Security controls

| ID | Control |
|----|---------|
| SEC-1 | Credentials come only from `DOCSYNC_GITHUB_TOKEN`, `DOCSYNC_ATLASSIAN_USER`, `DOCSYNC_ATLASSIAN_API_TOKEN` (TD-014). Never in config, output, logs, or errors. |
| SEC-2 | Redaction runs on every error message, summary line, and file-write error before display. It covers the GitHub token, the Atlassian user value, the Atlassian API token, `Authorization` header values and Basic base64 values (DR-075). |
| SEC-3 | TLS 1.2 is forced at start. HTTPS only. |
| SEC-4 | `-MaximumRedirection 0`. A 3xx response is a failure (UNUSABLE_RESPONSE). |
| SEC-5 | Owner and repo names match `^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$` and are not `.` or `..` (DR-049). |
| SEC-6 | The output path must resolve under `output/`. Reject symbolic links, reparse points, and paths outside the root (REFUSED). |
| SEC-7 | Remote text is written as plain Markdown text. Raw HTML and script tags are stripped by DD-7. |
| SEC-8 | Tests assert that no credential value appears in stdout, stderr, output file, or summary: the GitHub token, the Atlassian user value, the Atlassian API token, the `Authorization` header value, and the Basic base64 encoding of user:token (DR-075). |
| SEC-9 | Auth headers are built in memory only: Basic (`user:token`, base64) for Jira and Confluence; `Authorization: Bearer <token>` for GitHub. Header formats are UNVERIFIED for standalone REST until a human-run read-only check (DR-059). |
| SEC-10 | Before any URL is built, the Jira issue key must match `^[A-Z][A-Z0-9_]{1,31}-[1-9][0-9]{0,8}$` and the Confluence page ID must match `^[0-9]{1,20}$`. Every path segment is encoded with `[Uri]::EscapeDataString`. Query parameter names are fixed. The returned Jira `key` must equal the configured key, otherwise UNUSABLE_RESPONSE. |

## 5. Failure model

| Category | Meaning | Source status |
|----------|---------|---------------|
| AUTH_CREDENTIAL_MISSING | The source's credential env var is not set. Checked when that source is fetched, with no network call. Affects that source only (DD-10). | FAILED |
| AUTH_FAILED | HTTP 401 or 403 | FAILED |
| NOT_FOUND | HTTP 404 for the repository, issue or page, or for a README whose absence is not confirmed (DD-6) | FAILED |
| TIMEOUT | Request exceeded timeout | FAILED |
| API_ERROR | Other HTTP 4xx or 5xx | FAILED |
| NETWORK_ERROR | Transport failure | FAILED |
| UNUSABLE_RESPONSE | Non-JSON, 3xx, unexpected shape | FAILED |
| INTERNAL_ERROR | Unexpected exception | FAILED |
| CONFIG_INVALID | Config fails validation | REFUSED |

Only a README whose absence is confirmed by DD-6, or whose 200 content is genuinely empty (DR-071), shows "Not Available". Every other README outcome is handled as a GitHub failure.

Notices (not failures): EXISTING_OUTPUT_UNRECOGNIZED, EXISTING_OUTPUT_BACKED_UP, EXISTING_OUTPUT_PRESERVED, TEMP_CLEANUP_FAILED, BACKUP_CLEANUP_FAILED.

## 6. Behaviour

### 6.1 Pipeline

1. Preflight (config, output path, identifiers). Failure exits REFUSED before any network call.
2. Fetch each source independently. A source whose credential env var is missing is FAILED AUTH_CREDENTIAL_MISSING with no network call. Any other source failure is recorded; the remaining sources continue.
3. Normalize and render sections in fixed order: GitHub, Jira, Confluence.
4. Sync decides each section's content. A failed source keeps its existing section block when the existing document is Valid (EXISTING_OUTPUT_PRESERVED). Otherwise it shows "Source unavailable".
5. Write (6.6) only if at least one source succeeded. If every source failed, the output is not created, replaced or modified, even when a Valid document exists (AC-004, DR-051).
6. Exit code per DD-10. Print the sanitized summary.

### 6.2 Error mapping

| HTTP or condition | Category |
|-------------------|----------|
| 200 with JSON | Success |
| 401, 403 | AUTH_FAILED |
| 404 | NOT_FOUND |
| Timeout | TIMEOUT |
| Other 4xx or 5xx | API_ERROR |
| Transport exception | NETWORK_ERROR |
| 3xx, non-JSON, missing required field | UNUSABLE_RESPONSE |

### 6.3 Document format

- Starts with `# Project Documentation`, followed by `<!-- docsync:document -->`.
- Section blocks: `<!-- docsync:section-begin: github -->` ... `<!-- docsync:section-end: github -->`, the same for `jira` and `confluence`.
- Missing optional field: "Not Available" (6.7). Failed source: "Source unavailable".
- A valid existing document (Q-001) is readable UTF-8, non-empty, starts with the document marker, and contains each of the three section-begin and section-end pairs exactly once, in order. Any other existing file is Invalid (DR-057).
- Output is deterministic: same inputs give byte-identical content (UTF-8 without BOM, LF line endings, no timestamps inside section bodies).

### 6.4 Jira acceptance criteria (DD-4, DD-5, DD-7, DD-9)

Input is the DD-7 normalized description. Applied in this order, first match wins:

1. If `jira.acField` is configured, normalize its value with DD-7. If the result has non-whitespace content, use it as the AC content. The heading rule is not applied.
2. Otherwise scan the normalized lines in order. A line matching DD-5 starts an AC section. Inside a section, collect each list line (`- `) as one item, with the marker removed. Non-list lines (prose) are excluded. A section ends at the next heading-like line: a `#` heading, a bold-only line (`**text**`, with or without a colon), or the end of the description. Items from all AC sections are kept in document order. Lines outside AC sections are never collected, so functional, non-functional, product-owner and out-of-scope bullets are excluded.
3. If neither step yields at least one item, the AC field shows "Not Available".

Empty AC is always "Not Available" (JF-3 to JF-5). It is never a source failure and never an empty list. Items are shown one per bullet, in document order, with no deduplication.


### 6.5 Configuration keys

| Key | Required | Notes |
|-----|----------|-------|
| `github.owner`, `github.repo` | Yes | Validated per SEC-5 |
| `github.baseUrl` | No | Default `https://api.github.com`, HTTPS only |
| `jira.baseUrl`, `jira.issueKey` | Yes | Site root, DD-3 |
| `jira.acField` | No | Custom field ID for DD-9 |
| `confluence.baseUrl`, `confluence.pageId` | Yes | Site root, DD-3 |
| `output.path` | Yes | File under `output/`, file name `project-documentation.md` (DD-2). Example: `output/project-documentation.md`. |
| `http.timeoutSeconds` | No | Default 30, range 5 to 120 |

### 6.6 Safe write (ARCH-012)

- Not reached when every source failed (6.1 step 5).
- Preflight (ARCH-014, DR-073) checks that `<target>.docsync-tmp` and `<target>.docsync-backup` do not exist, whether or not the target exists. If either exists, the run is REFUSED (exit 2) before any network call, and nothing is changed.
- Temp file `<target>.docsync-tmp`. Never overwrite an existing file.
- If the target exists and is Invalid (unrecognized), create `<target>.docsync-backup` and verify its hash equals the original before proceeding.
- Write temp, then replace the target by rename.
- A temp or backup name that appears after preflight is a runtime ERROR (exit 1). Nothing is overwritten, the target is unchanged, and only files this run created are removed.
- Clean up only the temp and backup files created by this run. Cleanup failure is a notice.
- On any write error, the original target is left unchanged.

### 6.7 Optional fields (DR-043, DR-054)

| Source | Field | Outcome when absent, null or whitespace in a 200 response |
|--------|-------|------------------------------------------------------------|
| GitHub | repository description, default branch | Not Available |
| GitHub | repository object | Required. Not a JSON object: UNUSABLE_RESPONSE |
| GitHub | README | Confirmed absent (DD-6), or 200 with `content` empty or whitespace after decoding (DR-071): Not Available. 200 with non-empty decodable `content`: decoded text. Missing `content`, undecodable base64 or invalid UTF-8: GitHub FAILED UNUSABLE_RESPONSE. Other outcomes: GitHub FAILED with the DD-6 category, including a failed root listing (DR-072). |
| Jira | `key`, `summary`, `status` | Required. Missing or null, or `key` differs from the configured key: FAILED UNUSABLE_RESPONSE |
| Jira | `description`, acceptance criteria | Not Available |
| Confluence | `title` | Required. Missing or null: FAILED UNUSABLE_RESPONSE |
| Confluence | body | Not Available |

A source failure is never shown as Not Available. A resource that is missing or unusable is a source failure (Q-004). An unconfirmed README 404 is a source failure (DD-6).

### 6.8 Summary (ARCH-013, FR-008, AC-015)

Stdout only, one JSON object (Q-009). Example: a partial run in which Jira failed and Confluence succeeded.

```json
{"sources":{"github":{"status":"SUCCESS","category":null},"jira":{"status":"FAILED","category":"UNUSABLE_RESPONSE"},"confluence":{"status":"SUCCESS","category":null}},"outputWritten":true,"exitCode":3}
```

- `status` is SUCCESS or FAILED for every source that was attempted. `category` is a sanitized value from section 5 for FAILED, or null (DR-074).
- NOT_ATTEMPTED applies to every source only when the run is REFUSED before any network call.
- The summary reports real outcomes only. A source is never reported as NOT_ATTEMPTED in a run that reached the network.
- The summary has no timestamps, durations, paths or secret values (Q-011). It passes through SEC-2 redaction.

## 7. Traceability, test scenarios and resolution of design review findings

### 7.1 Requirements traceability

| Requirement (acceptance criteria) | Components | Design rules | Test scenarios |
|-----------------------------------|-----------|--------------|----------------|
| FR-001 (AC-013) | ARCH-002, ARCH-014 | SEC-10, 6.5 | TS-13, TS-17 |
| FR-002 (AC-009) | ARCH-005, ARCH-009 | DD-6, 6.7 | TS-01, TS-02, TS-05 |
| FR-003 (AC-014) | ARCH-006 | DD-4, DD-5, DD-9, 6.4, 6.7 | TS-02, TS-03, TS-14 |
| FR-004 (AC-010) | ARCH-007 | DD-3, DD-7, 6.7 | TS-01, TS-02 |
| FR-005 (AC-001) | ARCH-009, ARCH-011, ARCH-012 | DD-2, 6.1, 6.3 | TS-01 |
| FR-006 (AC-005, AC-006) | ARCH-009, ARCH-010, ARCH-011 | 6.3 | TS-09, TS-10 |
| FR-007 (AC-002, AC-003, AC-004, AC-012) | ARCH-004, ARCH-011, ARCH-012 | 5, 6.1, 6.6, 6.7, DD-10 | TS-02, TS-04 to TS-08, TS-12, TS-16, TS-18 |
| FR-008 (AC-012, AC-015) | ARCH-013 | 6.8 | TS-07, TS-15 |
| NFR-001 (AC-008) | ARCH-003, ARCH-008, ARCH-013 | SEC-1, SEC-2, SEC-8, SEC-9 | TS-11, TS-15 |
| NFR-002 (AC-011) | ARCH-001 to ARCH-014 | Section 3 module layout | Unit tests per module (section 3) |
| NFR-003 (AC-007) | ARCH-004 seam | Section 3 test layout | TS-01 to TS-11, TS-14 |
| NFR-004 (AC-005) | ARCH-009 | 6.3 | TS-09 |

Every AC-001 to AC-015 maps to at least one row above.

### 7.2 Test scenarios (AC-007, AC-014)

All scenarios use a mocked `Invoke-DocSyncTransport`. No live call is needed to pass them.

| ID | Scenario | Expected result |
|----|----------|-----------------|
| TS-01 | All three sources return complete 200 responses | Sections GitHub, Jira, Confluence in fixed order. Exit 0. Summary shows SUCCESS for all three. |
| TS-02 | Optional fields absent or null: GitHub description, default branch, README; Jira description and AC; Confluence body | Each shows "Not Available". Sources are SUCCESS. |
| TS-03 | Jira `summary` or `status` missing, or Jira `key` differs from configured | Jira FAILED UNUSABLE_RESPONSE. Other sources unaffected. |
| TS-04 | HTTP 401 from Jira, and separately from GitHub | AUTH_FAILED for that source. Others succeed. |
| TS-05 | (a) HTTP 404 for the Confluence page. (b) README 404 after a repository 200, with the root listing 200 and containing no README entry. (c) README 404 with the root listing containing `README.md`. (d) README 401 after a repository 200. (e) README 200 with `content` equal to an empty string. (f) README 200 with `content` that is not valid base64. (g) README 404 with the root listing returning 500. | (a) NOT_FOUND, Confluence FAILED. (b) README Not Available, GitHub SUCCESS. (c) GitHub FAILED NOT_FOUND. (d) GitHub FAILED AUTH_FAILED. (e) README Not Available, GitHub SUCCESS. (f) GitHub FAILED UNUSABLE_RESPONSE. (g) GitHub FAILED API_ERROR. |
| TS-06 | Timeout on Confluence, HTTP 500 on Jira | TIMEOUT and API_ERROR respectively. |
| TS-07 | One source fails, the others succeed, valid existing document present | Failed section byte-identical to the existing block. Successful sections updated. Exit 3. |
| TS-08 | All sources fail, run three times with existing Valid, existing Invalid, and no file | Exit 4. Output not created, replaced or modified (hash unchanged). |
| TS-09 | Same mocked input twice | Second output byte-identical to first. One marker pair per section. |
| TS-10 | Jira description changed between runs | Only the Jira section content changes. |
| TS-11 | Each of: GitHub token, Atlassian user value, Atlassian API token, `Authorization` header value, or Basic base64 string echoed in a 401 body or error text | Each value is absent from stdout, stderr, output file and summary. |
| TS-12 | (a) Existing unrecognized file, partial success: backup created and its hash verified before replace. (b) Temp or backup name already exists at preflight: REFUSED (exit 2), zero transport calls, original unchanged. (c) Temp name created between preflight and write: exit 1, existing files not overwritten, original unchanged. |
| TS-13 | Invalid config: missing `github.owner`, owner `..`, Jira key `kan4`, page ID `12a`, `http://` base URL, timeout 200 | REFUSED (exit 2). Zero transport calls. Output unchanged. |
| TS-14 | Jira AC fixtures JF-1 to JF-7 (below) | Results as listed below. |
| TS-15 | Summary for success, partial and REFUSED runs | Per-source statuses, NOT_ATTEMPTED on REFUSED, no secrets, no timestamps. |
| TS-16 | `DOCSYNC_GITHUB_TOKEN` unset; Jira and Confluence succeed | GitHub FAILED AUTH_CREDENTIAL_MISSING with zero GitHub transport calls. Jira and Confluence SUCCESS. Exit 3. Not REFUSED. |
| TS-17 | AC-013 positive: valid JSON with `github.owner`, `github.repo`, `jira.baseUrl`, `jira.issueKey`, `confluence.baseUrl`, `confluence.pageId` and `output.path` (`output/project-documentation.md`); no `http.timeoutSeconds`; all credential variables set | Configuration accepted with zero validation errors. Effective timeout is 30 seconds on every transport call. Zero output modifications before the first fetch. |
| TS-18 | AC-012 positive: Jira fails (AUTH_FAILED), GitHub and Confluence succeed, no existing output file | Jira section is the deterministic placeholder "Source unavailable". GitHub and Confluence sections are updated. Summary lists Jira FAILED AUTH_FAILED. Exit 3. |

Jira AC fixtures for TS-14. Each is a realistic `fields.description` value.

| ID | Fixture | Expected AC |
|----|---------|-------------|
| JF-1 | KAN-4 Markdown form, as observed by the read-only MCP read (ASM-007): `**Acceptance criteria:**` with `* AC-001:` to `* AC-008:` bullets, then two `**Additional acceptance criteria (...)**` headings carrying AC-009 to AC-015. Also bold product-owner, functional and non-functional sections whose bullets are not AC items. | Exactly 15 items in document order, AC-001 to AC-015, each equal to its bullet text. No item from any other section. |
| JF-2 | Jira wiki-markup form of JF-1: `h3. Acceptance criteria`, `* AC-001: ...` bullets, `*Additional acceptance criteria (...)*` headings, and `h3.` headings for the other sections | Same 15 items as JF-1, in the same order, as plain text. |
| JF-3 | No AC heading | "Not Available" |
| JF-4 | AC heading followed directly by another heading, or followed only by prose and no list items | "Not Available" |
| JF-5 | `description` null | Description and AC "Not Available" |
| JF-6 | `jira.acField` configured and non-blank | Dedicated field value used. Heading rule not applied. |
| JF-7 | `jira.acField` configured but null or whitespace | Falls through to the heading rule (JF-1 result) |

The fixtures are built from the KAN-4 layout observed through a read-only MCP read. They are not a substitute for a standalone REST check (ASM-007, ASM-010).

### 7.3 Resolution of design review findings (v6 and v7)

| Finding | Resolution |
|---------|-----------|
| DR-041 (HIGH) empty Jira AC | 6.4: one rule. Empty falls through to Not Available. TS-14 JF-4. |
| DR-042 (HIGH) KAN-4 heading format | DD-5 and 6.4 accept the bold and wiki forms, and multiple AC headings. TS-14 JF-1, JF-2. |
| DR-043 (HIGH) optional README vs retrieval failure | DD-6 and 6.7. TS-02, TS-05. Superseded in part by DR-061 (v7). |
| DR-044 (HIGH) Confluence endpoint | DD-3, ASM-003, ARCH-007: `<site>/wiki/api/v2/pages/<id>`. Live check OQ-002. |
| DR-045 (MEDIUM) Jira wiki markup | ASM-008, DD-7. TS-14 JF-2. |
| DR-046 (MEDIUM) output-root claim | DD-2 states the constraint explicitly. |
| DR-047 (MEDIUM) ARCH-012 signature | Section 3. |
| DR-048 (LOW) version 5 hash row | Removed. Section 8 gives version history only. |
| DR-049 (LOW) `.` and `..` names | SEC-5. TS-13. |
| DR-050 (HIGH) output filename and path | DD-2 and 6.5: `output.path` mandatory, file name `project-documentation.md`. TS-13. |
| DR-051 (HIGH) all sources fail | 6.1 step 5 and 6.6: no create, replace or modify. TS-08. |
| DR-052 (HIGH) traceability | 7.1 maps every FR, NFR and AC. |
| DR-053 (MEDIUM) NFR mapping | 7.1: NFR-002 to AC-011, NFR-003 to AC-007, NFR-004 to AC-005. |
| DR-054 (HIGH) optional fields | 6.7 gives a per-source outcome. TS-02. |
| DR-055 (HIGH) input validation | SEC-10 and ARCH-014: identifiers validated and segments encoded before any URL is built. TS-13. |
| DR-056 (MEDIUM) summary | 6.8: JSON on stdout, per-source status, NOT_ATTEMPTED. TS-15. |
| DR-057 (MEDIUM) valid document | 6.3 definition. TS-07, TS-08. |
| DR-058 (HIGH) AC-007 and AC-014 tests | DD-5, DD-7, 6.4 (ordered rule, all AC sections, heading-bounded). 7.2 TS-14 with fixtures JF-1 to JF-7 and exact expected results. Extraction order and non-AC text fixed in v8. |
| DR-061 (HIGH) README handling | DD-6 confirmation procedure, 6.7, §5 NOT_FOUND row, TS-05. Only a confirmed-absent README gives Not Available. Other failures follow AC-003. |
| DR-062 (HIGH) missing credentials | DD-10, 6.1 steps 1 and 2, §5 AUTH_CREDENTIAL_MISSING row, ARCH-014. Per-source FAILED, other sources continue, REFUSED only for config or path. TS-16. |
| DR-071 (HIGH) empty README vs malformed | DD-6 and 6.7. Genuinely empty 200 `content` is Not Available (optional, Q-004). Missing `content`, undecodable or invalid UTF-8 is UNUSABLE_RESPONSE. TS-05 (e), (f). |
| DR-072 (HIGH) failed root listing | DD-6. Failed listing gives GitHub FAILED with the listing's sanitized category. Confirmed absence still requires a 200 listing. TS-05 (g). |
| DR-073 (HIGH) collisions after fetch | DD-10 and 6.6. Temp and backup names checked in preflight (REFUSED, exit 2, no network). Later collisions are exit 1 with no overwrite. TS-12. |
| DR-074 (HIGH) NOT_ATTEMPTED in partial run | 6.8. Summary reports actual outcomes. NOT_ATTEMPTED only when REFUSED before any network call. TS-15. |
| DR-075 (HIGH) credential coverage | SEC-2, SEC-8, TS-11. Covers GitHub token, Atlassian user value, Atlassian API token, Authorization value and Basic base64. |
| DR-076 (HIGH) AC-012 and AC-013 positive paths | TS-17 (AC-013 valid config, 30-second default) and TS-18 (AC-012 placeholder with no valid existing document). |
| DR-077 (MEDIUM) README absence optional | Confirmed absent README is Not Available, consistent with Q-004 and AC-002. No requirement change. DD-6, 6.7, TS-05. |
| DR-059 (MEDIUM) GitHub auth header | SEC-9 and ASM-002: Bearer header marked UNVERIFIED for standalone REST. Live check required. |
| DR-060 (LOW) process content in DD-1 | DD-1 reduced to a pointer to `docs/lightweight-sdlc-workflow.md`. |

Other MEDIUM and LOW items: ARCH-005 no longer lists "recent commits", which no approved requirement asks for. ARCH-013 says JSON on stdout (Q-009). ARCH-007 requests `body-format=storage`. ASM-010 cites SEC-9, which now exists. RSK-001 points to TS-11.

### 7.4 Cross-check before review

- FR-001 to FR-008, NFR-001 to NFR-004 and AC-001 to AC-015 are mapped in 7.1.
- Failure paths: section 5 categories, 6.1 steps 2 to 5, 6.2 mapping, 6.6 write errors, and 6.7 per-field outcomes.
- Missing credential: DD-10, §5, 6.1 and TS-16 all state per-source FAILED AUTH_CREDENTIAL_MISSING. None says REFUSED.
- README: DD-6, §5, 6.7 and TS-05 all use the confirmed-absence rule. An unconfirmed 404 is never Not Available.
- Jira AC: DD-4, DD-5, 6.4, DD-7 and JF-1 to JF-7 use the same ordered rule. Empty is always Not Available.
- Output name and path: DD-2, 6.5, TS-13.
- Credentials: SEC-1, SEC-2, SEC-8, SEC-9, TS-11, TS-15, TS-16.
- DR-041 to DR-049 and DR-050 to DR-057 are listed in 7.3. v8 did not change their resolutions. Whether v8 reintroduces any of them is for the independent review to decide.
- This cross-check is by the author. It is not an independent review. The Design Review Agent verdict is recorded in `design-review.md`.

### 7.5 Residual risks

- OQ-001: whether a dedicated Jira AC field exists. The code reads it first if configured, so either case works. Needs a read-only check with human credentials.
- OQ-002 and DR-044: the `/wiki/api/v2` path has not been verified by a standalone REST call.
- DR-059: the GitHub Bearer header has not been verified by a standalone REST call.
- MCP reads confirm content only. They do not prove standalone REST authentication (ASM-010).
- Open MEDIUM items from design review v7 that v8 does not address (DR-063 to DR-069): see `history/design-review.v7.md`. They are carried into the implementation plan as test or documentation tasks, not as design changes.



## 8. Review history

| Version | Summary |
|---------|---------|
| 1 to 4 | See `history/architecture.v1.md` to `history/architecture.v4.md`. |
| 5 | Full draft, design review FAIL with DR-041 to DR-049. Preserved in `history/architecture.v5.md`. |
| 6 | Condensed design. Resolved DR-041 to DR-049. Design review FAIL with DR-050 to DR-060 (`history/design-review.v6.md`). |
| 7 | Targeted revision of v6, not a rewrite. Resolves DR-050 to DR-060 and remaining MEDIUM and LOW items (section 7.3). Design review FAIL with DR-061, DR-062, DR-058 (HIGH) (`history/design-review.v7.md`). Preserved in `history/architecture.v7.md`. |
| 8 | Targeted correction of v7 for DR-061, DR-062 and DR-058. Design review FAIL with 6 blocking findings (DR-071 to DR-076) and 15 optional findings (DR-077 to DR-091) (`history/design-review.v8.md`). Preserved in `history/architecture.v8.md`. |
| 8 (corrections) | Corrections for DR-071 to DR-077 applied under the documented lightweight development exception. Not reviewed. No design review PASS exists for this text. No revision cap change. |

## 9. Approval

Status: DRAFT. Awaiting design review and human approval at G2. No approval is recorded in this document. Approval is recorded only by the human-run approval script.
