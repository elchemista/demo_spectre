defmodule DemoSpectre.AgentServer do
  @moduledoc "The Root conversation stays available while mounted Activities and Activities work."
  use Spectre.Server, tools: DemoSpectre.AI, prompt_root: {:priv, :demo_spectre, "prompts"}

  alias DemoSpectre.{IntentClassifier, OutreachMission, Routing}

  @impl true
  def handle_flow({:assistant, :status}, _, ctx) do
    Routing.record(ctx)

    respond(
      ctx,
      "Agente disponibile. Ricerca e Memoria lavorano in processi separati: puoi usarle anche mentre una conferma è aperta."
    )
  end

  def handle_flow({:assistant, :history}, _, ctx) do
    Routing.record(ctx)

    effects =
      DemoSpectre.Events.history(ctx.identity.subject) |> Enum.count(&(&1.kind == :effect))

    respond(
      ctx,
      "Cronologia della sessione: #{effects} esiti locali. Il pannello GAM mostra il registro autorevole; la casella mostra i messaggi accettati."
    )
  end

  def handle_flow({:assistant, :info}, _, ctx), do: website_help(ctx)

  def handle_flow({:assistant, :consent_help}, _, ctx),
    do: respond(ctx, "Usa i pulsanti sulla richiesta GAM che vuoi confermare o annullare.")

  def handle_flow({:missions, :resume_delivery}, %{text: text}, ctx) do
    Routing.record(ctx)
    OutreachMission.resume(ctx, text |> String.split() |> List.last() |> String.downcase())
  end

  def handle_flow(
        {:missions, :website},
        %{text: text},
        %{routing: %{route: %{rule: %{regex: patterns}}}} = ctx
      ) do
    case Enum.find_value(patterns, &Regex.named_captures(&1, text)) do
      %{"action" => action, "url" => url} ->
        mode = if String.ends_with?(String.downcase(action), "bozza"), do: "bozza", else: "invia"
        Routing.record(ctx)
        OutreachMission.start(ctx, mode, url)

      nil ->
        website_help(ctx)
    end
  end

  def handle_flow({:missions, type}, %{text: text}, ctx)
      when type in [:website_draft, :website_delivery] do
    Routing.record(ctx)
    mode = if type == :website_delivery, do: "invia", else: "bozza"

    case get_in(ctx.routing, [:params, :website_urls]) || IntentClassifier.urls(text) do
      [url] ->
        OutreachMission.start(ctx, mode, url, text)

      [] ->
        await_website(ctx, mode, text, "Quale sito vuoi che analizzi? Incolla qui il link.")

      _urls ->
        await_website(
          ctx,
          mode,
          text,
          "Quale di questi siti vuoi che analizzi? Incolla un solo link."
        )
    end
  end

  def handle_flow({:conversation, :other}, _, ctx) do
    Routing.record(ctx)
    chat(ctx)
  end

  def handle_flow(:unmatched, _, ctx), do: chat(ctx)
  def handle_flow(_, _, ctx), do: website_help(ctx)

  @impl true
  def handle_result(:chat, {:generated, %{text: text}}, ctx) when byte_size(text) > 0,
    do: respond(ctx, text)

  def handle_result(:chat, _result, ctx), do: website_help(ctx)

  def handle_result({:website_url, mode, request}, {:ok, %Spectre.Input{text: url}}, ctx),
    do: OutreachMission.start(ctx, mode, String.trim(url), request)

  def handle_result({:website_url, _, _}, _result, ctx), do: no_response(ctx)
  def handle_result(tag, result, ctx), do: super(tag, result, ctx)

  if DemoSpectre.OutreachMission.available?() do
    @impl true
    def handle_activity(%{type: {:mount, name}}, {:failed, reason}, ctx),
      do: respond(ctx, "L’Activity #{name} si è interrotta (#{inspect(reason, limit: 4)}).")

    def handle_activity(%{ref: ref, restartable: true, label: goal}, {:failed, reason}, ctx),
      do:
        respond(
          ctx,
          "Missione «#{goal}» interrotta (#{inspect(reason, limit: 4)}). Per ripartire scrivi «Rilancia #{ref}»."
        )

    def handle_activity(%{type: {:mount, _}}, _, ctx), do: ctx

    def handle_activity(%{label: title, ref: ref}, :started, ctx) when is_binary(title),
      do: respond(ctx, "Missione avviata: #{title} (#{ref}).")

    def handle_activity(_, {:message, {:mission_status, status}}, ctx) do
      plan = Enum.map_join(status.steps, " → ", & &1.title)

      respond(
        ctx,
        "Missione: #{status.goal}. Passo corrente: #{status.step || "pianificazione"}. Piano v#{status.version}: #{plan}"
      )
    end

    def handle_activity(_, :cancelled, ctx), do: respond(ctx, "Missione fermata.")

    def handle_activity(_identity, :started, ctx),
      do: respond(ctx, "Missione Directive avviata. Puoi continuare a usare la chat.")

    def handle_activity(
          _identity,
          {:effect, {:governed, %{act: %{class: "demo.mission_email"}}} = result},
          ctx
        ) do
      DemoSpectre.Events.record_result(ctx.identity.subject, :sent, result)
      ctx
    end

    def handle_activity(_identity, {:completed, %{result: text}}, ctx) when is_binary(text),
      do: respond(ctx, text)

    def handle_activity(_identity, {:failed, reason}, ctx),
      do: respond(ctx, "Missione chiusa: #{inspect(reason, limit: 5, printable_limit: 180)}")

    def handle_activity(_identity, _event, ctx), do: ctx

    defp await_website(ctx, mode, request, message) do
      ctx
      |> respond(message)
      |> await_input({:website_url, ctx.interaction},
        accept: ~r{\A\s*https?://\S+\s*\z}iu,
        timeout: 120_000,
        on_result: {:website_url, mode, request}
      )
    end
  else
    defp await_website(ctx, _mode, _request, message), do: respond(ctx, message)
  end

  defp chat(ctx), do: generate(ctx, :chat, purpose: :chat, planning: false, on_result: :chat)

  defp website_help(ctx) do
    respond(
      ctx,
      "Posso cercare un contatto su un sito e preparare un’email. Indicami il link e dimmi cosa vuoi ottenere. Apri la pagina di esempio o chiedi memoria, diagnostica o notifiche per provare le altre funzioni."
    )
  end
end
