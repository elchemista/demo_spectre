# Spectre 0.4 Playground

A Phoenix LiveView chat with one AgentServer, two independent Activity GenServers
and one shared GAM Domain. PostgreSQL/Ecto stores the authority history, Domain
records and Server checkpoints. The default model is deterministic and needs no
API key.

![The chat, Activity confirmations and shared GAM inspector](docs/screenshots/showcase.png)

## Missioni dalla chat

Nel destinatario Agente scrivi **Nuova missione: confronta i preventivi e poi prepara una tabella**.
La chat mostra l'avvio e la domanda dell'Activity. Puoi scrivere **Mostra il piano**,
**Modifica la missione: includi i tempi di consegna** o **Ferma la missione**.
Rispondi nel campo della singola missione. Con più missioni aperte, specifica il riferimento
mostrato all'avvio. Se una missione fallisce, la chat mostra il motivo. Scrivi **Rilancia** seguito dal riferimento per ripartire con lo stesso obiettivo. Il comando chat della demo funziona anche in modalità offline.
Il modello configurato per Directive compone e aggiorna il piano. Le azioni
di Memoria, Outreach e le approvazioni GAM continuano ad avere il proprio destinatario.

## Run

Requirements: Elixir 1.19+, OTP 28+, Node 22, PostgreSQL 17+, Rust 1.91+ and a C
build toolchain with OpenSSL headers and pkg-config. Native dependencies are
built even with the deterministic model.

```sh
docker compose up -d db
mix setup
export LIGHTPANDA_INSTALL_DIR="$HOME/.local/share/demo-spectre/browser-1.0.4"
bash scripts/install_browser.sh
export LIGHTPANDA_PATH="$LIGHTPANDA_INSTALL_DIR/lightpanda"
mix phx.server
```

Open **http://localhost:4000**. Compose exposes PostgreSQL on loopback port
**5433** and retains its data in a named volume. `mix setup` fetches dependencies,
creates/migrates the development database and builds assets.

The browser installer verifies the pinned Lightpanda 1.0.4 Linux x86_64 artifact.
The dedicated directory keeps an existing browser installation untouched;
`LIGHTPANDA_PATH` makes the selected executable explicit. On another platform, follow the [Lens browser guide](https://github.com/elchemista/spectre_lens/blob/main/docs/STANDALONE.md)
and set `LIGHTPANDA_PATH` to the executable. `PORT` changes the web port; local
fixture links follow it. Tests use port 4002.

### Source dependencies

[`spectre.lock.exs`](spectre.lock.exs) pins the core and nine packages to exact
Git commits; [`mix.lock`](mix.lock) locks their dependency graph. Public-source
builds use those commits by default.

Development and test builds use sibling working trees when the core and all nine
packages are present. Mix resolves them in the untracked `mix.local.lock`.
Set `SPECTRE_LOCAL_DEPS=1` to require sibling paths or `SPECTRE_LOCAL_DEPS=0` to
use the committed revisions. Production uses the committed revisions by default.

## Website mission with Directive 0.2.0

The committed source pins load Spectre `0.4.2`, ExGAM `0.1.0` and Directive `0.2.0`.
After setting up PostgreSQL and Lightpanda as above, run the demo in development.

```sh
mix setup
mix phx.server
```

If using the sibling checkout mode, restart Phoenix after updating Core or
Directive so the running VM loads the new dependency code.

1. Open the demo and select **Missione · salva bozza** or **Missione · salva e invia**.
2. Directive opens the page with Lens, reads it and selects the observed
   contact. It proposes `save_draft` using the email the model prepared.
3. Approve the save card to write the draft to the private `data/drafts` directory.
   Find its recipient, subject and body under **Casella**.
4. In send mode, the Activity uses the saved recipient, subject and body to
   prepare a separate GAM delivery request. After approval, the message appears
   in [the dev mailbox](http://localhost:4000/dev/mailbox) through Swoosh's local
   adapter. The Activity reports delivery after GAM records the outcome.

The demo uses Directive's `handle_invocation/3` for the transition from saving
to sending. The application draft table stores the draft reference, session,
Activity binding and whether a delivery attempt has started. The draft store
keeps contact and message bytes in private files. The send executor checks the
same saved content again after GAM admission and claims delivery atomically
before calling Swoosh.

If an Activity stops between the two approvals, find the draft reference in
**Casella** and type `riprendi invio DRAFT_REF` in the same session. A new
Activity loads the saved draft and asks for approval again. Recovery holds the
PostgreSQL ledger head lock through the change of Activity binding. If GAM has
already admitted an earlier delivery, check its outcome in GAM and the
development mailbox before taking further action.

A revision of a running mission can replace a draft whose send has yet to be
admitted. This opens a fresh save request. When delivery was already admitted,
the Activity observes the original outcome and reports it. The host can submit
this control through `DemoSpectre.Session.revise_activity/3`.

With [OpenRouter enabled](#optional-openrouter), write a request as you would
to an assistant. For example, `https://elchemista.com/en cerca e crea una bozza`
or `Trova un contatto su https://elchemista.com/en e prepara una mail per chiedere una call`.
The Root answers ordinary chat using recent turns from the same session. You can
mention a site in one message, then ask `Puoi cercare un contatto su quel sito e
preparare una bozza?` in the next. The LLM router identifies the mission intent,
and Spectre uses the URL you supplied. If the site is unclear, the Root asks
for a single link. GAM asks before saving or delivering.
The demo Stack explicitly enables `allow_new_plans: true` on Directive.
With two missions open, `Modifica la missione REF: includi i tempi di consegna`
changes only the plan whose execution reference replaces `REF`.

The demo also supports the offline commands `missione bozza URL` and
`missione invia URL`. Lens uses a dedicated
public browser for these URLs and allows the local fixture pages through the
demo's existing fixture browser. The Root can answer `status` or route to a
Activity while a mission is waiting. A page without a unique
contact produces an analysis with no draft to approve. The default model runs
without credentials and the mailbox stays inside the development app.

## Try it

1. **Apri sito di esempio** visits a local website through real Lightpanda.
   Research uses Lens, Directive and Prism, then streams a deterministic draft.
2. Kinetic parses the completed Action Language and proposes an email through
   GAM. Inspect the exact recipient and body, then choose **Confermo** or
   **Annulla**. The local mailbox appears under **Casella**; no SMTP is configured.
3. Saving the result in Mnemonic needs a separate confirmation. **Memoria**
   recalls it through the independent Knowledge Activity. Opening the same link
   again recalls the saved result and proposes no new email.
4. Leave Research's confirmation pending and choose **Salva nota**,
   **Diagnostica** or root `status`. Knowledge and root continue independently.
   **Identità e processi** shows the separate PIDs and shared Domain.
5. **Sospendi** schedules closure after 30 seconds. **Riprendi** creates a fresh
   Presentation; an older confirmation cannot approve the new revision.
6. **Notifica Beam**, **Hello + consenso** and **Prova una pagina senza email**
   exercise local delivery, the Logger action and the no-contact path.

Use the exact controls on a consent card. An untargeted “yes” never guesses
which Activity or request to approve. Email, memory save, learning and forgetting
have independent confirmations. Rendering a card is not consent.

**Esplora la memoria** offers search, recall and reflection with sources;
**Mappa** inspects the graph. `impara Rilascio - Esegui i test` proposes reusable
knowledge. **Dimentica…** hides the selected record after confirmation; it does
not erase all derived entities. The default **Memoria** button searches
contact-related terms rather than listing every saved note.

**Prova parafrasi** exercises real Vettore retrieval with a deterministic intent
encoder. The reviewed public IntentDataset is separate from private Mnemonic
memory; automatic collection of chat text is disabled.

## Shared GAM

![Spectre 0.4 Playground: Shared GAM](docs/assets/readme-architecture.svg)

[Diagram source](docs/assets/readme-architecture.mmd).

Spectre starts one ExGAM Domain for the session with `storage: :ledger`.
**Identità e processi** in the inspector shows the Domain ID and installed
ExGAM version. Each Server owns its callbacks, workers, pending intentions and
separately scoped checkpoint. Root
operation permissions and each mount's `governed:` references both apply;
installing a tool or mounting an Activity grants no additional authority.

The [source walkthrough](docs/SHARED_GAM.md) explains the callbacks, presentation
correlation and parallel-Activity exercise. The inspector reads paginated,
payload-free GAM diagnostics and retains at most 200 displayed records. It
reacts to change notifications rather than polling the complete ledger.

External approval by a second independent AgentServer is described in the
[core guide](https://github.com/elchemista/spectre/blob/main/docs/EXTERNAL_APPROVALS.md),
including a transport without Pulse. This demo uses local UI consent and does
not implement a personal approver chat.

## PostgreSQL and history

One supervised `DemoSpectre.Repo` serves all sessions. Domain and checkpoint
identities are scoped automatically, so simultaneous sessions do not share a
literal checkpoint key.

| Tables | Purpose |
| --- | --- |
| `spectre_gam_heads`, `spectre_gam_batches` | Canonical append-only GAM history |
| `spectre_gam_projection_heads`, `spectre_gam_projection_rows` | Current Domain records, recoverable from verified history |
| `spectre_server_store` | Mutable coordination records and Server checkpoints |

Run `mix ecto.migrate` before starting an upgraded application. Startup performs
no migrations or history deletion. With the Ledger-backed Domain store, command
processing loads historical dependencies as needed and releases them afterward;
archive queries can be paged from the database.

Development defaults are `postgres:postgres` at `localhost:5433`, database
`demo_spectre_dev`. Tests use the separate `demo_spectre_test` database, with an
ordinary connection pool so independent workers make real commits. `mix test`
and `mix precommit` create/migrate that test database and retain its histories.

Use `PGHOST`, `PGPORT`, `PGUSER` and `PGPASSWORD` for another local server. An
absolute `PGHOST` selects a Unix socket directory. `DATABASE_URL` overrides the
application connection and is required in production; `TEST_DATABASE_URL` is the
separate test override.

From `iex -S mix phx.server`:

```elixir
import Ecto.Query
alias DemoSpectre.{History, Repo}

Repo.all(from h in "spectre_gam_heads", order_by: [desc: h.revision],
  limit: 5, select: %{domain: h.domain_ref, revision: h.revision})

domain = "demo:..." # choose an actual returned Domain
{:ok, head} = History.head(domain)
page = History.batches(domain, 0, 5)
{:ok, entry_count} = History.verify(domain)
{:ok, metadata} = History.record(domain, :domain, :metadata)
{:ok, records, cursor} = History.records(domain, :acts, limit: 5)
# If cursor is non-nil, request the next page:
# History.records(domain, :acts, limit: 5, after: cursor)
```

These trusted administrative reads also work after the Session stops.
`batches/3` returns at most 100 metadata rows with an exclusive revision cursor.
`record/3` and `records/3` return typed Domain records, which may contain private
operation data; they are not browser endpoints. `verify/1` verifies history one
atomic batch at a time and loads only trusted installed schemas.
The same queries read archived sessions created before ExGAM. Spectre.GAM.Projection decodes
their stored projection rows without rewriting the database.

### Optional private payload storage

By default, application payloads use the ordinary configured storage. To keep
that content outside GAM, Domain projection and coordination tables, configure
an application adapter before opening a Session:

```elixir
Application.put_env(:demo_spectre, :payload_store,
  {DemoSpectre.Payloads, directory: "/private/demo-payloads"})
```

The example writes private local files and returns random object IDs. It does
not encrypt them. Replace `put/3` and `fetch/3` with your encryption, object store
or database policy; Spectre imposes no digest or ID format. Existing inline
history is not migrated by changing this setting. External content retention
and backups belong to the application.

Callbacks run in workers outside the Server/Domain process. Checkpoint writes
still form an ordered durability barrier for that Server, with a 30-second
payload timeout by default. An adapter failure does not fall back to saving
private content inline. Trusted code can resolve a protected checkpoint with
`Spectre.Server.Checkpoint.decode_snapshot(bytes, payload_store: config)`.

## Package coverage

| Package | Exercised behavior |
| --- | --- |
| Lens | Real browser extraction and tab cleanup against local fixtures |
| Kinetic | Real Action Language parsing, planning and governed proposals |
| Mnemonic | Save, learn, search, recall, reflection, graph and forget |
| Prism / Directive | Model selection and a native website mission with scoped tools and consent |
| Beam | Local notification admission and receipt |
| Pulse | Protocol inspection; no remote transport configured |
| Ledger / Lab | PostgreSQL history/checkpoints and bounded diagnostics |

The deterministic model exercises the normal streaming boundary. It is a
repeatable integration fixture, not a model-quality or neural-embedding benchmark.

## Optional OpenRouter

Set `DEMO_MODEL=openrouter`, `OPENROUTER_MODEL` and `OPENROUTER_API_KEY` securely
in the environment, then restart. A key alone does not enable remote calls.
The optional adapter uses Req for routing and generation. It sends the current
message and up to five recent chat turns for natural language routing and
replies. Regex commands and exact dataset matches stay available. The offline
demo exercises vector similarity with its fixture encoder. During generation,
the adapter can also send page excerpts and recalled session memory.
Unset `DEMO_MODEL` to restore the offline demo and its deterministic streaming.

## Verification and boundaries

Run `mix precommit`, then the Chromium suite against the running development
server. See [the verification guide](docs/VERIFICATION.md) for commands, database
checks and the [CI workflow](.github/workflows/verify.yml).

Each browser connection creates a fresh identity, Domain and Server tree.
Closing it stops that tree but preserves PostgreSQL history and local Mnemonic
files under ignored `data/`. Reloading creates a new session; reconnecting an old
account/session is not implemented. The showcase has no account authentication.
All deliveries stay in the local development mailbox.

The [Spectre blog](https://spectre.guide) contains articles and the
[GAM manifesto](https://spectre.guide/en/governed-act-model).
