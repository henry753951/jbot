# Contracts

Single source of truth for everything that crosses a process boundary.

## Add a synced value

1. Add or extend a message in `proto/jbot/v1/<domain>.proto`.
2. Declare the topic in `topics/<domain>.yaml` (names start with `<domain>/`):

   ```yaml
   - name: drive/params
     message: jbot.v1.DriveParams
     kind: state        # state | stream | command
     owner: any         # hub | robot | phone | dashboard | service | any
     persist: true      # state only: survive hub restarts
   ```

3. `just gen`, commit the generated files with the change.

`docs/architecture.md` describes what each kind means.

## Changing messages

Never reuse or renumber a field. Remove a field by deleting it and adding
`reserved <number>;`. Keep one domain per file so parallel PRs rarely touch the
same file.
