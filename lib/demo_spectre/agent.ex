defmodule DemoSpectre.Agent do
  @moduledoc """
  Declares recognition and mounts two independent Activity Server processes.

  Both children automatically reuse the root AgentServer's GAM Domain and
  authority ledger. Each mount keeps local state and pending intentions;
  `governed:` restricts the root operation permissions rather than granting more.
  """
  use Spectre.Agent, stack: DemoSpectre.AI, server: DemoSpectre.AgentServer

  # Deterministic encoder + real Vettore index. Replace the encoder to test semantic quality.
  embedding(DemoSpectre.IntentEmbedding, model: "demo-intents-v1")

  intent_dataset(Spectre.Router.SemanticCache.Learned,
    sources: ["priv/intents/prepared.jsonl"],
    search: [method: :quantized, min_score: 0.95, limit: 2],
    collect: [enabled: false]
  )

  classifier(DemoSpectre.Model,
    prompt: &DemoSpectre.IntentClassifier.prompt/1,
    llm_opts: [structured_output?: false, max_attempts: 1, max_tokens: 64, llm_timeout: 15_000]
  )

  router(strategies: [:regex, :intent_dataset, :llm_classifier])

  flow :assistant do
    on(:status, regex: ~r/^(status|stato)$/i)
    on(:info, regex: ~r/^(info|aiuto)$/i)
    on(:history, regex: ~r/^(history|cronologia)$/i)
    on(:consent_help, match_with: [:regex], regex: ~r/\A\s*(?:confermo|annulla)\s*\z/iu)
  end

  flow :missions do
    on(:resume_delivery,
      match_with: [:regex],
      regex: ~r/\A\s*riprendi\s+invio\s+[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\s*\z/i
    )

    on(:website,
      match_with: [:regex],
      regex: [
        ~r"\A\s*missione\s+(?<action>bozza|invia)\s+(?<url>https?://\S+)\s*\z"iu,
        ~r"\A\s*(?<url>https?://\S+)\s+(?<action>salva\s+(?:(?:la|una)\s+)?bozza|salva\s+e\s+invia|invia)\s*\z"iu,
        ~r"\A\s*(?<action>salva\s+(?:(?:la|una)\s+)?bozza|salva\s+e\s+invia|invia)\s+(?:(?:per|da)\s+)?(?<url>https?://\S+)\s*\z"iu
      ]
    )

    on(:website_draft, match_with: [:llm_classifier])
    on(:website_delivery, match_with: [:llm_classifier])
  end

  flow :conversation do
    on(:other, match_with: [:llm_classifier])
  end

  # The child gets its own Server, but reuses the root's existing GAM connection.
  activity(DemoSpectre.Activities.Outreach,
    as: :outreach,
    governed: [{{:activity_mount, :outreach}, :kinetic, :send_email}, :save_report]
  )

  # Consent for this mount cannot approve Outreach's separate pending requests.
  activity(DemoSpectre.Activities.Knowledge,
    as: :knowledge,
    governed: [
      :save_report,
      :forget_memory,
      :learn_memory,
      :send_notice,
      {{:activity_mount, :knowledge}, :kinetic, :log_hello}
    ]
  )
end
