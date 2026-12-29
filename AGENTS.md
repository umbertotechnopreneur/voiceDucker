# VoiceDucker repository instructions

<!-- vibe-workspace:common:start -->
## Shared engineering rules

- Use English for source, documentation and Git history. Reply in the owner's preferred language. Keep changes focused and preserve unrelated work.
- Keep `main` and `dev` as the permanent branches. Use a temporary branch for changes to `dev` and squash it after review. Promote `dev` to `main` through a pull request that preserves ancestry. Remove temporary branches after verifying integration. Preserve work already on either permanent branch.
- Require a pull request for `main` where GitHub supports it. Use zero required reviewer approvals and retain the owner's administrator bypass. Protect `main` and `dev` from force pushes and deletion. Respect required checks and unresolved conversations. Obtain explicit owner authorization for Git delivery.
- Start or rerun remote CI/CD only when the owner explicitly requests that run. Use `workflow_dispatch` as the only entry event. Reusable workflows may run as part of an explicitly dispatched workflow. Pushes, pull requests, tags, releases, schedules, and ordinary project scripts must never launch CI/CD.
- Use the smallest requested build scope. Select the project, platform, architecture, and configuration where applicable. Use Debug for local development by default. All-target builds, release publication, and Store packaging require an explicit request.
- Run builds and tests only with explicit owner authorization, and report what was actually verified. Safe local policy and syntax inspection may verify configuration changes without building or running workflows.
- Keep artifact retention scoped to the relevant channel and target. Preserve the previous successful set until the replacement is complete. Keep package provenance and checksums where applicable. Published release assets require separate authorization to remove.
- Keep private business notes, credentials, machine paths, logs and generated output out of Git. Keep temporary output in the project's ignored artifacts directory and remove task-owned intermediates when done.
- Keep open work in `.github/tasks/todo.md`, reusable lessons in `lessons.md`, durable technical decisions in `memory.md`, and the latest completed activity in `done.md`. Keep records concise and link to their source instead of duplicating it.
- Use one public launcher under `scripts/` for the interactive menu and direct commands. Preserve existing automation and keep support files internal.
- Use the solution root's ignored `artifacts/` for all generated builds, packages, logs and intermediates. Scope temporary files to `artifacts/tmp/` and clean each run's scratch data on success and failure. Keep project scratch out of AppData, home directories and system temp.
- Prefer the newest compatible shared tools and package caches. Use WiX 5 for Windows installers. Recreate missing inputs after cleanup from trusted sources, validating downloads and keeping build-only copies under `artifacts/`.
- Keep only the latest successful development set per product, platform, architecture and required channel. Stage replacements separately and retain the previous set until success. Preserve published assets and unrelated files.
<!-- vibe-workspace:common:end -->

## Purpose

This is Umberto Giacobbi's MIT-licensed utility, part of the VibeWare initiative,
for lowering playing audio sessions
while the user's communications microphone is above a signal threshold. Keep it
small and understandable. The existing crash reporter is documented in the README.
Do not add speech transcription, recording, additional telemetry, network calls
or startup registration without a request.

## Platform and ownership

- Use WinUI 3 and the Windows App SDK; do not replace the UI with Windows Forms.
- The audio engine owns microphone capture and active playback Core Audio sessions.
  Never adjust system master volume or muted or silent sessions.
- Capture playback-session volume baselines when the app opens and keep them
  unchanged until it exits, including across Disable/Enable and external mixer
  changes. Capture new sessions when first observed. These are safety restoration
  levels for Disable and exit. Normal listening volume is separate: the slider
  displays actual volume and edits it through the model; the worker derives normal
  volume using the current reduction. Voice applies that reduction to normal volume,
  and silence returns to it. Never
  derive normal volume from an intermediate fade or an app-generated callback.
  Report restoration failures instead of claiming audio was restored.
- Keep application state and rules in the application object model. The UI renders
  immutable model snapshots and sends typed commands. It must not read the mixer,
  own settings or license policy, classify microphone levels, or control capture
  directly. UI-only focus, editing, scroll, window geometry and animation state
  may remain in view adapters.
- Use one app-lifetime audio worker for capture lifecycle, observations, detection,
  session discovery and mixer writes, including discovery while capture is off.
- Keep microphone capture opt-in and in memory only. The saved **Enable microphone
  on startup** opt-in is off by default, independent of **Start with Windows**, and
  applies to every app launch, including manual launches. Start capture only after
  the playback snapshot and normal license checks. Changing the preference does
  not start microphone capture immediately.
- Tag all mixer writes with the app's EventContext and receive external session
  volume/mute changes through Core Audio callbacks, including while disabled.
  Unregister callbacks, stop UI timers and release audio resources on exit.
  Callback handling must not block or create a separate background process.
- Preserve the approved VibeWare logo's pixels and transparency. Follow its
  lo-fi 1980s computing style without neon effects.

## Workflow

- Read `README.md` and inspect Git status before editing.
- Keep generated outputs and logs out of Git. Pin package versions.
- Sign local and authorized release executables and Windows installers with the owner's personal Certum certificate and a timestamp. Connect SimplySign in the current Windows account; use the public thumbprint to disambiguate when needed. Keep Store signing separate and do not change package identity or publisher automatically.
- Do not add migration paths or compatibility branches solely for older app versions.
  Keep current user choices and runtime safety checks; they are not legacy support.
- Announce any planned app launch, close, termination or restart before doing it,
  including during installation. Do not open or close the app, toggle microphone
  monitoring or change playback volumes for validation. These actions can disturb
  the owner's live audio session; leave functional verification to the owner.
- Keep public documentation in English; discuss work with the owner in Italian.
- Follow VibeWare's shared `templates/APP-PUBLICATION.md` guidance for the main
  footer, About disclosure, repository/site/manifesto links and centered Terms
  and Privacy links. The shared legal pages cover applications that reference
  them; retain app-specific data handling in this repository's documentation.
- Scroll the entire main workspace, including the footer, in one area without
  a visible vertical scrollbar. Keep the footer at the bottom when content fits.
  Right-align the VibeWare text and Manifesto link.
  Keep About, Terms and Privacy centered on the bottom row; do not hide or fade them.
- When the owner requests an installer, announce any planned app stop or restart.
  Obtain explicit authorization before installing or reinstalling software. Preserve
  saved settings, and follow the saved **Enable microphone on startup** preference
  when an authorized installation includes launching the app. Build, installation,
  interactive audio checks and other validation require their own requested scope.

## Shared publication interface

Follow VibeWare templates/APP-PUBLICATION.md: centered About app · Terms · Privacy, first-person About disclosure, application and VibeWare GitHub links, personal site, and This is VibeWare · Manifesto. Use the generic website legal pages with app-specific data documentation. Scroll the whole main workspace including the footer without a visible vertical scrollbar; keep the footer at the bottom when content fits. Do not hide or fade footer links. Right-align the VibeWare text and Manifesto link. Keep About links available.

## Local build layout

Run `pwsh -NoProfile -File ./scripts/VoiceDucker.ps1` from this checkout for the menu. Use direct commands for automation.
