---
artifact: design-review
run_id: "<run-id>"
version: 1
depends_on:
  - artifact: requirements
    version: 1
    content_sha256: "<requirements-content-sha256>"
  - artifact: architecture
    version: 1
    content_sha256: "<architecture-content-sha256>"
generated_by: "design-review-agent"
content_sha256: ""   # written after the canonical hash is computed
status: "DRAFT"
---

# Design Review

## 1. Reviewed Artifact

| Field | Value |
|---|---|
| Architecture version | <N> |
| Architecture content SHA-256 | <hash this review covers> |

If the architecture hash changes after this review, the verdict is STALE and the review must be repeated.

## 2. Verdict

Verdict: <PASS / FAIL>

PASS requires zero open high-severity findings.

## 3. Coverage Check

| Requirement ID | Covered by | Result |
|---|---|---|
| FR-001 | ARCH-001 | <COVERED / GAP> |

## 4. Findings

| ID | Severity | Architecture section | Finding | Recommendation | Status |
|---|---|---|---|---|---|
| DR-001 | <HIGH / MEDIUM / LOW> | <section reference> | <finding> | <recommendation> | OPEN |

Every finding cites an architecture section.

## 5. Checks Performed

- Requirement coverage: <result>
- Internal consistency: <result>
- Security: <result>
- Testability: <result>
- Operability: <result>
- Dependency safety: <result>

## 6. Revision Count

Design revisions used: <0 / 1 / 2> of 2 (cap from .sdlc/config.json).
