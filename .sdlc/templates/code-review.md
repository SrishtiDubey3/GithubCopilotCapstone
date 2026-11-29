---
artifact: code-review
run_id: "<run-id>"
version: 1
depends_on:
  - artifact: impl-plan
    version: 1
    content_sha256: "<impl-plan-content-sha256>"
  - artifact: implementation-log
    version: 1
    content_sha256: "<implementation-log-content-sha256>"
generated_by: "code-review-agent"
content_sha256: ""   # written after the canonical hash is computed
status: "DRAFT"
---

# Code Review

## 1. Reviewed Snapshot

| Field | Value |
|---|---|
| Snapshot ID | <SHA-256 of the SDLC-SNAPSHOT-V1 manifest> |
| Base SHA | <git SHA> |
| Review round | <1 / 2 / 3> of 3 (cap from .sdlc/config.json) |

Verdict applies only to this snapshot ID. Any change to the snapshot requires a new review.

## 2. Verdict

Verdict: <APPROVE / CHANGES_REQUESTED>

## 3. File Coverage

| File | Task | Reviewed |
|---|---|---|
| <path> | TASK-001 | YES |

Every file in the snapshot is reviewed.

## 4. Findings

| ID | Severity | File | Line | Finding | Recommendation | Status |
|---|---|---|---|---|---|---|
| CR-001 | <HIGH / MEDIUM / LOW> | <path> | <line> | <finding> | <recommendation> | OPEN |

Every finding has a file location and a recommendation.

## 5. Checks Performed

- Correctness: <result>
- Security: <result>
- Error handling: <result>
- Test coverage (unit and integration present): <result>
- Clarity and DRY: <result>
- Dependency safety: <result>

## 6. Contested Findings

| Finding ID | Reason contested | Human decision (G5) |
|---|---|---|
| <CR-###> | <reason> | PENDING |

Agents must not record approval here. Approval is recorded only in approvals.json by the recorder script.
