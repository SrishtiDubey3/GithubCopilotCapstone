---
artifact: requirements
run_id: "<run-id>"
version: 1
depends_on: []
generated_by: "requirements-agent"
content_sha256: ""   # written after the canonical hash is computed (see artifact-metadata.schema.json)
status: "DRAFT"
---

# Requirements

## 1. Sources

| Source ID | Type | Reference (sanitized) | Status |
|---|---|---|---|
| SRC-1 | <Jira item / Confluence page / local document / pasted text> | <sanitized reference> | <VERIFIED / NOT VERIFIED> |

## 2. Functional Requirements

| ID | Statement | Source | Status |
|---|---|---|---|
| FR-001 | <statement> | SRC-1 | ACTIVE |

## 3. Non-Functional Requirements

| ID | Statement | Source | Status |
|---|---|---|---|
| NFR-001 | <statement> | SRC-1 | ACTIVE |

## 4. Acceptance Criteria

| ID | Criterion | Traces to | Status |
|---|---|---|---|
| AC-001 | <observable, testable criterion> | FR-001 | ACTIVE |

Requirement IDs are never reused. Superseded items keep their ID with status SUPERSEDED.

## 5. Assumptions

- <assumption, or "None">

## 6. Open Questions

| ID | Question | Blocking | Answer |
|---|---|---|---|
| Q-001 | <question> | Yes / No | <answer or PENDING> |

## 7. Gaps and Ambiguities

- <gap, or "None">

## 8. Out of Scope

- <item, or "None">

## 9. Approval

| Gate | Requirement | Status |
|---|---|---|
| G1 | Requirements approval (version and content hash) | PENDING |
| G1-C | Local commit of this file (separate approval) | NOT COMMITTED |

Agents must not record approval here. Approval is recorded only in approvals.json by the recorder script.
