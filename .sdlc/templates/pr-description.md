---
artifact: pr-description
run_id: "<run-id>"
version: 1
depends_on:
  - artifact: requirements
    version: 1
    content_sha256: "<requirements-content-sha256>"
  - artifact: verification-report
    version: 1
    content_sha256: "<verification-report-content-sha256>"
  - artifact: code-review
    version: 1
    content_sha256: "<code-review-content-sha256>"
generated_by: "pull-request-agent"
content_sha256: ""   # written after the canonical hash is computed
status: "DRAFT"
---

# Pull Request Description

## 1. Preconditions

| Condition | Status |
|---|---|
| Verification PASS on snapshot | <YES / NO> |
| Code review APPROVE on the same snapshot | <YES / NO> |
| Required artifacts APPROVED and not STALE | <YES / NO> |

If any condition is NO, this text is not produced.

## 2. Summary

<two to four sentences>

### Development method

- Built with GitHub Copilot in VS Code using the Agentic SDLC framework (custom agents, `target: github-copilot`).
- Stages followed: Requirements, Architecture, Design Review, Implementation Planning, Implementation, Code Review, Verification, Pull Request, with human approval gates G1 to G8.
- Agents that produced artifacts in this run: <agent names from the `generated_by` front matter of the run's artifacts>.
- Human decisions: approvals and review verdicts were recorded by the operator.

## 3. Changes Made

| Task | Summary | Files |
|---|---|---|
| TASK-001 | <summary> | <paths> |

## 4. Test Evidence

| AC ID | Result | Evidence reference |
|---|---|---|
| AC-001 | <PASS / NOT VERIFIED> | verification-report.md, section 3 |

## 5. Known Limitations

- <limitation, or "None">

## 6. Reviewer Checklist

- [ ] Requirements traceability matches the AC-to-evidence matrix
- [ ] Code review findings are resolved or contested with a recorded decision
- [ ] No protected paths changed (see .sdlc/config.json)
- [ ] No secrets or identifiers in the diff

## 7. Changelog Entry

Applied to CHANGELOG.md only after G8 approval.

- <entry>

## 8. Manual Steps

No PR is created by the agent. Pushing (G10) and PR creation (G11) are human actions unless a mechanism is validated.

## 9. Approval

| Gate | Requirement | Status |
|---|---|---|
| G8 | PR text and changelog entry approval | PENDING |
| G9 | Scripted commit of remaining deliverables | PENDING |
| G10 | Push (human action only) | PENDING |
| G11 | PR creation (not defined in v1) | NOT APPLICABLE |

Agents must not record approval here. Approval is recorded only in approvals.json by the recorder script.
