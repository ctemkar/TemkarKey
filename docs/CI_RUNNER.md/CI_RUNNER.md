# macOS CI runner (self-hosted)

The `macOS core logic` job in `.github/workflows/ci.yml` runs on a
self-hosted GitHub Actions runner on Chetan's MacBook (Apple silicon,
labels `self-hosted`, `macOS`, `ARM64`). GitHub-hosted macOS runners
queued for hours, so the Mac does this job itself. Android and
Windows jobs stay on GitHub-hosted Ubuntu runners.

## Security locks (public repo)

This repo is public, so the runner must never execute code from
strangers:

1. Repo Settings > Actions > General > "Fork pull request workflows"
   is set to **Require approval for all external contributors**
   (the strictest option).
2. The workflow itself guards the macOS job with an `if:` so it only
   runs for pushes to `main`, manual `workflow_dispatch` (which needs
   write access), and pull requests whose head branch is in
   `ctemkar/TemkarKey` itself
   (`github.event.pull_request.head.repo.full_name`).
   **Fork pull requests never run on the self-hosted runner**; their
   macOS job is skipped (the job name says so).
3. Workflow permissions are `contents: read`.
4. The runner registration token is never committed to this repo.

Do not weaken any of these while the runner is registered.

## Start / stop / remove

The runner lives in `~/actions-runner` on the Mac (adjust if setup
used another folder).

- Start (foreground, Ctrl-C to stop):

  ```sh
  cd ~/actions-runner && ./run.sh
  ```

- Install as a background service (starts at login):

  ```sh
  cd ~/actions-runner && ./svc.sh install && ./svc.sh start
  ```

- Stop the service:

  ```sh
  cd ~/actions-runner && ./svc.sh stop
  ```

- Remove completely: stop/uninstall the service
  (`./svc.sh uninstall`), then remove the runner in GitHub under
  Settings > Actions > Runners, or run
  `./config.sh remove --token <removal-token>` with a fresh token
  from that page. Then delete `~/actions-runner`.

## When the Mac is asleep or offline

Jobs that need the runner simply queue in GitHub Actions until the
Mac wakes and the runner reconnects; they do not fail just for
waiting (GitHub eventually cancels very old queued jobs). Android
and Windows jobs are unaffected. If a macOS job sits queued, check
that the Mac is awake, online, and the runner service is running;
Settings > Actions > Runners shows it as Idle/Active when healthy.
