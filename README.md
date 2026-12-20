# GithubCopilotCapstone

## Configuring implementation scope (human operator)

Implementation is fail-closed. Before the Implementation Agent can enter the implementation stage, the operator must set both fields in `.sdlc/config.json`:

- `paths.implementationAllowed`: repository-relative paths or prefixes the agent may write (empty by default).
- `snapshot.codeScope.include`: the paths included in the code snapshot. It must cover `implementationAllowed`.

Paths must not overlap `paths.implementationProtected` or `snapshot.codeScope.exclude`. Absolute paths, drive-qualified paths, `..` and `.` segments, `.git`, partial wildcards, and globs with no literal prefix are refused. Symlink and reparse-point handling is limited to the path-resolution helper and is not verified for every write path, so the operator must not rely on it. Enforcement is workflow-level: scripts check the scope, but they do not prevent arbitrary filesystem edits.
## Running the tests

Automated tests live in `tests\` and use Pester. Two suites run side by side because they target different Pester major versions:

| Suite | Path | Pester | Covers |
| --- | --- | --- | --- |
| Framework | `tests\framework` | 3.4.0 | SDLC scripts (approval, commit, snapshot, sanitize, validate) and structural checks of every `.github\agents\*.agent.md` file |
| DocSync | `tests\docsync` | 5.7.1 | DocSync modules (config, sources, sanitizing, sync, output) using fixtures in `tests\docsync\fixtures` |

Run everything from the repository root (exit code 0 means all passed):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\Invoke-Tests.ps1
```

Run one suite with `-Suite Framework` or `-Suite DocSync`. Agent tests are structural: they prove the instructions exist and match the design, not that a model follows them.
