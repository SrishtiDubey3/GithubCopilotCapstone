# GithubCopilotCapstone

## Configuring implementation scope (human operator)

Implementation is fail-closed. Before the Implementation Agent can enter the implementation stage, the operator must set both fields in `.sdlc/config.json`:

- `paths.implementationAllowed`: repository-relative paths or prefixes the agent may write (empty by default).
- `snapshot.codeScope.include`: the paths included in the code snapshot. It must cover `implementationAllowed`.

Paths must not overlap `paths.implementationProtected` or `snapshot.codeScope.exclude`. Absolute paths, drive-qualified paths, `..` and `.` segments, `.git`, partial wildcards, and globs with no literal prefix are refused. Symlink and reparse-point handling is limited to the path-resolution helper and is not verified for every write path, so the operator must not rely on it. Enforcement is workflow-level: scripts check the scope, but they do not prevent arbitrary filesystem edits.