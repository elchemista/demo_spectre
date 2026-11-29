# Verify the 0.4 playground

The demo combines real PostgreSQL/Ecto, Lightpanda, LiveView and Spectre package
operations with a deterministic model and local mailbox. The
[CI workflow](../.github/workflows/verify.yml) reproduces the committed Git pins.
It needs no model credentials.

## Prepare

Follow the [README setup](../README.md#run), including the dedicated browser
installation and `LIGHTPANDA_PATH`, then verify:

```sh
"$LIGHTPANDA_PATH" version
elixir scripts/check_spectre_pins.exs
```

The browser version should be `1.0.4`, matching CI. Selecting an existing nightly
binary exercises a different browser build.
The database listens on port 5433. Development and test use separate database
names and URL overrides. Do not point `TEST_DATABASE_URL` at application data:
tests commit histories that remain after completion.

Public-source verification leaves `SPECTRE_LOCAL_DEPS` unset and runs
`mix deps.get --check-locked`; neither `mix.lock` nor `spectre.lock.exs` should
change. Sibling development sets `SPECTRE_LOCAL_DEPS=1` explicitly and uses an
untracked `mix.local.lock` for the working trees.

## Native Directive mission

With Spectre `0.4.2`, ExGAM `0.1.0` and Directive `0.2.0`, run the mission integration
tests against PostgreSQL and Lightpanda. They check the saved draft on disk,
separate GAM confirmations and the exact received message in Swoosh.

```sh
SPECTRE_LOCAL_DEPS=1 mix test test/demo_spectre/directive_mission_test.exs
```

With the development server running, exercise the same flow in Chromium.

```sh
npm run test:browser -- test/browser/directive_mission.spec.cjs
```

## Unit, LiveView and PostgreSQL tests

```sh
ERL_FLAGS='+S 4:4' mix precommit
```

The alias checks source pins, compiles with warnings as errors, formats source,
creates/migrates the test database and runs ExUnit. Integration tests use real
commits across supervised workers rather than a shared Sandbox transaction.
They cover:

- simultaneous sessions with distinct Domain/checkpoint keys;
- consent, rejection and presentation correlation across both Activity Servers;
- canonical history verification and paginated Domain reads after Session exit;
- opt-in external payload storage, recovery and absence of a private canary
  from GAM batches, Domain rows and coordination checkpoints.

The payload example uses private files without encryption. Its tests establish
the configured adapter behavior; ordinary unconfigured storage remains inline.

## Real browser workflow

In one terminal, leave `DEMO_MODEL` unset and run:

```sh
mix phx.server
```

In another terminal:

```sh
npm ci
npx playwright install chromium ffmpeg
npm run test:browser
```

Playwright uses `/usr/bin/chromium` when present, otherwise its downloaded
Chromium. `CHROMIUM_PATH` selects another executable; `DEMO_URL` changes the
base URL from `http://localhost:4000`. Lightpanda remains the actual Lens browser;
Chromium drives the LiveView UI.

The suite exercises the nine-package workflow, simultaneous Activity requests,
separate approvals, stale controls, 30-second expiry, reconnection and malformed
client events. It runs one browser worker to keep these real-time scenarios
repeatable. Reports are in ignored `playwright-report/` and `test-results/`.

## Inspect persisted data

Use the bounded [history examples](../README.md#postgresql-and-history) to read a
persisted Domain after its Session stops. `History.head/1` reads its ledger head;
`History.verify/1` verifies canonical batches; `History.records/3` pages the
current persisted Domain records. A changed revision invalidates the record
cursor. These administrative APIs may return private payloads and are not
exposed by the UI.

The LiveView inspector is separate: it receives redacted diagnostic projections
and caps displayed records. A transient inspection failure keeps the last
snapshot and offers retry without stopping the Agent.

## Scope

These checks verify the deterministic local application and the exact sources
used by that run. They do not establish production endurance, remote provider
quality, SMTP delivery or a remote approver chat. Core and package suites cover
their own lower-level failure, recovery and transport contracts. Re-run the
clean-source workflow after changing any dependency pin.

## ExGAM integration — 2026-11-28

The demo working tree passed `mix precommit` (60 tests) and all 21 Playwright
scenarios in Chromium 158 with Spectre `d641c20`, Hex `ex_gam 0.1.0`,
PostgreSQL 18.7 and Lightpanda 1.0.4. The model ran in deterministic mode and
mail was delivered to the local Swoosh mailbox.

In a separate browser session, rejecting the first log request and confirming
the second produced one log receipt. The inspector's revision (35), Acts (3)
and Outcomes (3) matched an independent replay of that Domain from PostgreSQL.
Across copies of the two November 17 demo databases, all 74 Domain histories
verified from genesis (1,821 entries), and all 9,637 stored projection rows
decoded with the new reader.

## Verified source snapshot — 2026-11-17

The ten public Git revisions in `spectre.lock.exs` were fetched with
`mix deps.get --check-locked`, with local overrides disabled. Their checkouts
matched the manifest and both lockfiles remained unchanged during verification.

- `mix precommit`: **44 tests passed**, including PostgreSQL history, replay,
  payload privacy and LiveView checks; compilation passed with warnings as errors.
- `npm run test:browser`: **20 scenarios passed**, including the complete
  nine-package workflow, separate approvals, replay rejection, actual expiry,
  lost rendering acknowledgements, session isolation and mobile layout.

This run used Elixir 1.20.4 / OTP 29, PostgreSQL 18.7, Lightpanda 1.0.4 and
Chromium 157. PostgreSQL ran in an isolated cluster selected through `PGHOST`
and `PGPORT`.
