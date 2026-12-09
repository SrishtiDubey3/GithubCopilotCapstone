---
artifact: verification-report
run_id: "<run-id>"
version: 1
depends_on:
  - artifact: requirements
    version: 1
    content_sha256: "<requirements-content-sha256>"
  - artifact: impl-plan
    version: 1
    content_sha256: "<impl-plan-content-sha256>"
  - artifact: code-review
    version: 1
    content_sha256: "<code-review-content-sha256>"
generated_by: "verification-agent"
content_sha256: ""   # written after the canonical hash is computed
status: "DRAFT"
---

# Verification Report

## 1. Result

| Field | Value |
|---|---|
| Snapshot ID | <SHA-256 of the SDLC-SNAPSHOT-V1 manifest> |
| Code review verdict on this snapshot | <APPROVE> |
| Overall result | <PASS / FAIL / NOT VERIFIED> |

PASS only when every required AC has observed passing evidence.

## 2. Commands Executed

| Command | Purpose | Exit code | Evidence reference |
|---|---|---|---|
| <command> | <unit / integration / lint> | <code> | evidence/<file> |

If a command is missing, its result is NOT VERIFIED with a reason.

## 3. AC-to-Evidence Matrix

| AC ID | Test IDs | Evidence | Result |
|---|---|---|---|
| AC-001 | TC-001 | evidence/<file> | <PASS / FAIL / NOT VERIFIED> |

## 4. Coverage Analysis

- Negative scenarios: <covered / gap>
- Edge and boundary scenarios: <covered / gap>

## 5. Gaps

| ID | Gap | Affected AC | Proposed action |
|---|---|---|---|
| GAP-001 | <gap> | AC-001 | <action> |

## 6. Proposed Tests

Proposed tests are written as a diff. They require G6 approval, a new snapshot, a code review of the test diff, and a rerun.

| Test ID | Covers | Diff reference | G6 status |
|---|---|---|---|
| TC-010 | AC-001 | <diff reference> | PENDING |

## 7. Flaky Tests

| Test | Run 1 | Run 2 (single rerun) | Note |
|---|---|---|---|
| <test> | <PASS / FAIL> | <PASS / FAIL> | <note> |

## 8. Assertion Changes

Heuristic diff check for removed or loosened assertions: <none detected / list>. This check supports human review. It is not a technical guarantee.

## 9. Approval

| Gate | Requirement | Status |
|---|---|---|
| G7 | Verification report acceptance | PENDING |

Agents must not record approval here. Approval is recorded only in approvals.json by the recorder script.
