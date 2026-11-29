# Two Activity servers, one automatic GAM

This demo uses the Spectre 0.4 automatic integration. The Agent owns the
conversation entry point; Research and Knowledge each run ordinary Server
callbacks in a separate GenServer. Spectre connects them to the root's existing
GAM boundary and its separate Domain process.

```text
LiveView → Session (configured consumer and UI relay)
              │
              └── AgentServer ────────────┐
                    ├── OutreachServer ──┼──→ automatic Server.GAM
                    └── KnowledgeServer ─┘           │
                                                    ↓
                                          one Domain / authority ledger
                                                    │
                                          admission → Act → adapter → Outcome
```

There is no `DemoSpectre.Host`, Domain per Activity, copied ledger or manually
implemented Activity ingress. Mounting an Activity creates no additional grant.

## What is shared and what stays local

| Shared within the chat | Local to each Agent/Activity Server |
| --- | --- |
| GAM Domain, authority ledger and automatic execution boundary | GenServer mailbox, callbacks and assigns |
| Authenticated session identity and root operation configuration | Workers, result continuations and streams |
| Evidence, Decisions, Acts, Outcomes and Duties | Pending intentions and exact presentation correlation |
| Installed Stack and supervised browser/memory resources | Coordination checkpoint under its own key |

The shared kernel orders admission. Separate processes allow cognition and
workers to progress concurrently; concurrency does not authorize effects or
override the kernel's rules. Activity invocation Evidence identifies the mount,
module, interaction and command responsible for each proposal.

## Follow the actual source

1. [ai.ex](../lib/demo_spectre/ai.ex) installs the nine packages once. The generated
   helpers are available in both Activity Server callback modules selecting this
   Stack; resources remain in the supervised Stack runtime.
2. [agent.ex](../lib/demo_spectre/agent.ex) declares root flows and mounts
   `:outreach` and `:knowledge`. Each `governed:` list restricts the operations
   that mount may propose. For example, only Outreach lists its scoped
   `{{:activity_mount, :outreach}, :kinetic, :send_email}` operation.
3. [session.ex](../lib/demo_spectre/session.ex) starts the root once with session
   identity, `storage: :ledger`, operation configuration and `consumer: self()`.
   Its Stack-owned Ledger uses the application Ecto Repo; root and Activity
   checkpoints use separate automatically scoped database keys.
   Spectre creates GAM and passes its existing connection to the children. This
   module relays authenticated UI input and events; it implements no GAM kernel.
4. [outreach_server.ex](../lib/demo_spectre/activities/outreach_server.ex) uses Lens,
   the completed model result and Kinetic to propose an email. Its business
   callback checks the recipient against the observed page. The plain
   [Contacts parser](../lib/demo_spectre/contacts.ex) reads only structured
   `mailto:` destinations and semantic page text, records URL and observation
   provenance, and refuses to choose among distinct contacts. It does not scan
   `inspect(page)`, model context or arbitrary metadata. Observed presence is
   not permission: the contact is bound to a separate confirmation. GAM handles the
   presentation, consent, admission, Act, execution and Outcome.
5. [knowledge_server.ex](../lib/demo_spectre/activities/knowledge_server.ex) uses the
   same installed tools for memory and diagnostics. Its state, pending requests
   and native `handle_info` remain independent of Outreach's Server. Plain
   `Knowledge.Memory` and `Knowledge.Diagnostics` modules separate result
   presentation without introducing another process or bypassing Server helpers.
   An unknown successful continuation records a diagnostic and reports the
   mismatch; it cannot crash the callback or retry an already performed effect.
6. [chat_live.ex](../lib/demo_spectre_web/live/chat_live.ex) renders each exact
   Presentation and acknowledges rendering separately from approval. Its
   decision is relayed through Session to
   `Spectre.Server.decide(agent, activity_mount, presentation_ref, decision)`. The
   framework checks the originating mount and presentation; model text is not
   treated as user consent.

The root `gam:` operations and the mount's `governed:` references must both
permit an effect. Installed capabilities alone grant no authority. Application
callbacks can add business restrictions; they cannot create consent, widen
authority or replace kernel admission.

## Try two pending mounted Activities

1. Choose **Apri sito di esempio**. Wait for Research's email confirmation.
2. Leave it open and choose **Salva nota**. Knowledge can prepare its own memory
   request while Research is waiting.
3. Open **Identità e processi**: Research and Knowledge have different PIDs under
   the same Domain. Root `status` remains available.
4. Confirm Research's email only. Knowledge's note still requires its own
   decision. Research's subsequent save request also requires separate approval.
5. Reject Knowledge's note. This does not reject another pending request or
   undo the email already executed.
6. Inspect **Registro GAM**. It is the shared projection of Evidence, Decisions,
   Acts, Outcomes and Duties, not a merge of independent Activity audit logs.

Replayed, mismatched or stale controls cannot approve another request. An
untargeted “yes” never guesses which Activity to approve. Rendering acknowledgement
alone is not approval, and admission alone is not proof of successful execution;
the observed Outcome supplies that fact.

## Timers and recovery

**Sospendi** changes topic within Research and schedules an audited closure after
30 seconds. That Activity owns the pending intention; the shared Domain records
its lifecycle transition. **Riprendi** before expiry creates a fresh
Presentation. An old confirmation cannot approve that new revision.

Closing an intention or stopping an Activity does not erase a committed Act,
ambiguous Outcome or unresolved Duty. Child checkpoints preserve local
continuations under separate keys, while the authority history and command
journal keep their coherent shared storage. A new browser session in this demo
starts a new identity and Domain; automatic reattachment to an old chat is not
part of this showcase.

## Inspection without polling the authority ledger

The authenticated Session consumer subscribes with `Spectre.Server.subscribe/1`.
Checkpoint and shared GAM changes trigger notifications, coalesced by LiveView
before reading a fresh projection. There is no recurring full-ledger poll.
Transient read errors and disappearing Activity processes return diagnostic errors
instead of terminating Session. The UI retains its last snapshot with a retry
control; only the actual monitored Session shutdown disconnects the chat.
A failed notification subscription retries independently of snapshot reads.

`Spectre.Lab.inspect(agent, :operational, limit: 50)` reads bounded checkpoint
metadata for the developer panel. `Spectre.Server.gam_inspect/2` supplies safe
record identifiers, kinds, statuses and correlations with global counts. It
excludes effect arguments, evidence payloads and private application state.
`Session.snapshot/1` and page retrieval enforce the same UI owner as consent.

The record panel loads 50 records per page and retains at most 200 displayed
records. Its cursor is bound to one GAM revision; a changed revision resets to
the first page. Displayed pages are diagnostic views, not persistence or a second
Ledger. The consent UI still renders exact Presentations from their dedicated
events; redacting diagnostics does not hide what the user is asked to approve.

A checkpoint is current retained state, not a complete event log. Lab's trace
contract reports its coverage explicitly; it cannot infer missing historical
routing, discarded commands or the model's reasoning.

## Verification

The Chromium suite exercises simultaneous Activity requests, isolated confirmation,
stale controls and real expiry timers. The all-nine-package workflow uses both
Mounted Activities and the real shared GAM, with a deterministic model and local mailbox.
The core's all-tools Activity integration also asserts email/save Acts and Activity
invocation Evidence through the root's single GAM projection.

See [the verification guide](VERIFICATION.md), the [core Activity contract](https://github.com/elchemista/spectre/blob/main/docs/ACTIVITY_MOUNTS.md)
and the [GAM manifesto](https://spectre.guide/en/governed-act-model).
