if Code.ensure_loaded?(Spectre.Directive.Activity) do
  defmodule DemoSpectre.OutreachActivity do
    @moduledoc "Delegates research to Directive and advances email delivery from GAM outcomes."
    use Spectre.Activity, prompt_root: {:priv, :spectre_directive, "prompts"}

    alias DemoSpectre.MissionTools
    alias Spectre.Directive.Activity, as: Directive

    @impl Spectre.Activity
    def handle_start(%{send_after_save: send?} = args, ctx) do
      Directive.handle_start(args, assign(ctx, :send_after_save, send?))
    end

    @impl Spectre.Activity
    def handle_signal(_signal, %{assigns: %{delivery_pending: true}} = ctx), do: ctx
    def handle_signal(signal, ctx), do: Directive.handle_signal(signal, ctx)

    @impl Spectre.Server
    def handle_result({:directive, _}, _result, %{assigns: %{delivery_pending: true}} = ctx),
      do: ctx

    def handle_result({:directive, _}, %{analysis_error: message}, ctx),
      do: finish(ctx, message)

    def handle_result({:directive, _}, %{contact: nil, title: title}, ctx),
      do: finish(ctx, "Pagina analizzata: #{title}. Nessun contatto univoco osservato.")

    def handle_result({:directive, _}, {:governed, %{outcome: %{status: :succeeded}}}, ctx),
      do: draft_saved(ctx)

    def handle_result({:directive, _}, {:governed, _}, ctx),
      do:
        finish(ctx, "Salvataggio della bozza annullato o fallito. L’esito è disponibile in GAM.")

    def handle_result(:delivery, {:governed, %{outcome: %{status: :succeeded}}}, ctx),
      do: finish(ctx, "Email consegnata alla casella di sviluppo.")

    def handle_result(:delivery, {:governed, %{act: nil}}, ctx),
      do: finish(ctx, "Bozza salvata. Invio annullato.")

    def handle_result(:delivery, {:governed, %{outcome: %{status: status}}}, ctx)
        when status in [:failed, :definitive_no_effect],
        do: finish(ctx, "Consegna fallita. La bozza è ancora disponibile in Casella.")

    def handle_result(:delivery, _result, ctx),
      do:
        finish(
          ctx,
          "Bozza salvata. Verifica l’esito dell’invio nella casella di sviluppo e in GAM."
        )

    def handle_result(tag, result, ctx), do: Directive.handle_result(tag, result, ctx)

    defp draft_saved(%{assigns: %{send_after_save: true}} = ctx) do
      case MissionTools.saved_draft_arguments(ctx.identity.subject, ctx.activity.ref) do
        {:ok, args} ->
          ctx
          |> assign(:delivery_pending, true)
          |> call_tool({:website_mission, :send_draft}, args, on_result: :delivery)

        {:error, :unknown_mission_reference} ->
          finish(ctx, "Bozza salvata. La richiesta di invio richiede il recupero della bozza.")
      end
    end

    defp draft_saved(ctx),
      do: finish(ctx, "Bozza salvata. Puoi leggerla nella casella della sessione.")

    defp finish(ctx, text), do: complete(ctx, %{result: text})
  end
end
