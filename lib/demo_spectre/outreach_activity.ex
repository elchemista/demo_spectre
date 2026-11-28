defmodule DemoSpectre.OutreachActivity do
  @moduledoc "Delegates research to Directive and advances email delivery from GAM outcomes."

  if match?(
       {:module, Spectre.Directive.Activity},
       Code.ensure_compiled(Spectre.Directive.Activity)
     ) and
       macro_exported?(Spectre.Directive.Activity, :__using__, 1) do
    use Spectre.Directive.Activity

    @reconciliation_timeout 15_000

    @impl Spectre.Activity
    def handle_start(%{resume_draft: ref}, ctx) do
      ctx
      |> assign(:delivery, %{draft_ref: ref})
      |> call_tool({:website_mission, :resume_draft}, %{"draft_ref" => ref}, on_result: :resumed)
    end

    def handle_start(%{send_after_save: _} = args, ctx),
      do: super(args, assign(ctx, :outreach, args))

    @impl Spectre.Activity
    def handle_signal(
          {:effect, {:governed, %{act: %{class: "demo.mission_email"}}} = result},
          %{assigns: %{delivery: %{}}} = ctx
        ),
        do: handle_result(:delivery, result, ctx)

    def handle_signal({:revise, notes}, %{assigns: %{delivery: %{draft_ref: ref}}} = ctx) do
      ctx
      |> assign(:delivery_revision, notes)
      |> call_tool({:website_mission, :delivery_status}, %{"draft_ref" => ref},
        on_result: :delivery_status
      )
    end

    def handle_signal(signal, %{assigns: %{outreach: %{}}} = ctx), do: super(signal, ctx)
    def handle_signal(_signal, ctx), do: ctx

    @impl Spectre.Directive.Activity
    def handle_invocation(
          %{tool: {:website_mission, :analyse_site}},
          %{analysis_error: message},
          ctx
        ),
        do: finish(ctx, message)

    def handle_invocation(
          %{tool: {:website_mission, :analyse_site}},
          %{contact: nil, title: title},
          ctx
        ),
        do: finish(ctx, "Pagina analizzata: #{title}. Nessun contatto univoco osservato.")

    def handle_invocation(
          %{tool: {:website_mission, :save_draft}, args: args},
          {:governed, %{outcome: %{status: :succeeded}}},
          ctx
        ),
        do: draft_saved(ctx, args)

    def handle_invocation(%{tool: {:website_mission, :save_draft}}, {:governed, _}, ctx),
      do: finish(ctx, "Salvataggio della bozza fallito. Le bozze già salvate restano in Casella.")

    def handle_invocation(%{tool: {:website_mission, :save_draft}}, {:consent, status}, ctx)
        when status in [:rejected, :expired, :closed_by_policy],
        do: finish(ctx, "Il consenso al salvataggio della bozza è stato chiuso.")

    def handle_invocation(_, _, _), do: :cont

    @impl Spectre.Server
    def handle_result(:resumed, {:ok, %{arguments: args}}, ctx), do: propose_delivery(ctx, args)

    def handle_result(:resumed, {:error, :delivery_already_started}, ctx),
      do: finish(ctx, "Questa bozza ha già un tentativo di invio. Controlla l’esito in GAM.")

    def handle_result(:resumed, _result, ctx),
      do: finish(ctx, "La bozza non è disponibile per il recupero in questa sessione.")

    def handle_result(:delivery_status, {:ok, :editable}, ctx), do: revise_draft(ctx)

    def handle_result(:delivery_status, {:ok, :moved}, %{assigns: %{outreach: %{}}} = ctx),
      do: finish(ctx, "La bozza è stata presa in carico da un’altra missione.")

    def handle_result(:delivery_status, {:ok, :moved}, ctx), do: revise_draft(ctx)

    def handle_result(:delivery_status, {:ok, :admitted}, ctx),
      do:
        await_reply(ctx, {:delivery_reconciliation, ctx.activity.revision},
          on_result: :delivery_wait,
          timeout: @reconciliation_timeout
        )

    def handle_result(:delivery_status, _result, ctx), do: delivery_uncertain(ctx)
    def handle_result(:delivery_wait, _result, ctx), do: delivery_uncertain(ctx)

    def handle_result(:delivery, {:governed, %{outcome: %{status: :succeeded}}}, ctx),
      do: finish(ctx, "Email consegnata alla casella di sviluppo." <> revision_notice(ctx))

    def handle_result(:delivery, {:governed, %{act: nil}}, ctx),
      do: finish(ctx, "Bozza salvata. Invio annullato.")

    def handle_result(:delivery, {:consent, :rejected}, ctx),
      do: finish(ctx, "Bozza salvata. Invio annullato.")

    def handle_result(:delivery, {:consent, status}, ctx)
        when status in [:expired, :closed_by_policy],
        do: finish(ctx, "Bozza salvata. Il consenso all’invio è stato chiuso.")

    def handle_result(:delivery, {:governed, %{outcome: %{status: status}}}, ctx)
        when status in [:failed, :definitive_no_effect],
        do:
          finish(
            ctx,
            "Consegna fallita. La bozza è ancora disponibile in Casella." <> revision_notice(ctx)
          )

    def handle_result(:delivery, _result, ctx), do: delivery_uncertain(ctx)

    def handle_result(tag, result, ctx), do: super(tag, result, ctx)

    defp draft_saved(%{assigns: %{outreach: %{send_after_save: true}}} = ctx, args),
      do: propose_delivery(ctx, args)

    defp draft_saved(ctx, _args),
      do: finish(ctx, "Bozza salvata. Puoi leggerla nella casella della sessione.")

    defp propose_delivery(ctx, %{"observation_id" => ref} = args) do
      ctx
      |> assign(:delivery, %{draft_ref: ref})
      |> call_tool({:website_mission, :send_draft}, args, on_result: :delivery)
    end

    defp revise_draft(%{assigns: %{outreach: args, delivery_revision: notes}} = ctx) do
      args = update_in(args.context.demo_website_mail.request, &Enum.join([&1, notes], "\n"))
      handle_start(args, assign(ctx, %{delivery: nil, delivery_revision: nil}))
    end

    defp revise_draft(ctx),
      do: finish(ctx, "Invio ritirato. La bozza recuperata resta disponibile in Casella.")

    defp revision_notice(%{assigns: %{delivery_revision: notes}}) when is_binary(notes),
      do: " La revisione è arrivata dopo l’ammissione dell’invio."

    defp revision_notice(_ctx), do: ""

    defp delivery_uncertain(ctx),
      do:
        finish(
          ctx,
          "Bozza salvata. Esito dell’invio da verificare nella casella di sviluppo e in GAM."
        )

    defp finish(ctx, text), do: complete(ctx, %{result: text})
  end
end
