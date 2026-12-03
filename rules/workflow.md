# Workflow rules

## Git

- Never run `git add` or `git commit` on my initiative, and never as a side effect of another task.
- Stage and commit only when I explicitly ask for it in the current request.
- Never run `git commit -a`, `git commit --amend`, `git rebase`, or `git push` unless I explicitly ask for it.
- Read-only Git commands (`git status`, `git diff`, `git log`) may be run at any time.

## Firmware devices

- Building firmware does not authorize flashing or erasing a device.
- Flash, monitor, chip-info, and erase commands that affect hardware run only when I explicitly request them.

## Deletion

- Delete files without asking only inside `/tmp/opencode-work`; this is the single allowed zone for autonomous cleanup.
- Deleting anything inside the repository (`/workspace`) always requires an explicit confirmation from me.
- Deleting anything else on the filesystem is forbidden by the configuration.

## Temporary files

- Create every temporary or scratch file for a test or a check under `/tmp/opencode-work/<task>`.
- Never create temporary files inside the repository or the workspace, and never leave them in the project tree.
- Delete the temporary directory as soon as the test or the check is finished (`rm -rf /tmp/opencode-work/<task>`).
- If a test leaves temporary files behind, clean them up before reporting the result.
