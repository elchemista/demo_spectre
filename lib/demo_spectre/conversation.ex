defmodule DemoSpectre.Conversation do
  @moduledoc "Uses the Root Server's session history for chat and contextual website requests."

  alias DemoSpectre.IntentClassifier
  alias Spectre.Server.{Router, Services}

  @turn_limit 5
  @message_limit 1_000

  @doc "Runs the Spectre router and attaches the user-supplied website choices to mission routes."
  @spec route(module(), Spectre.Input.t(), keyword()) :: Router.result()
  def route(agent, input, opts) do
    # The demo encoder groups words for reproducible fixtures. Use the model for free text.
    opts =
      if Application.get_env(:demo_spectre, :model_mode) == :openrouter,
        do: Keyword.put(opts, :semantic_search?, false),
        else: opts

    case Router.route(agent, input, opts) do
      {:ok, {:missions, type} = key, %{input: %{text: text}} = routing}
      when type in [:website_draft, :website_delivery] ->
        previous = opts |> Keyword.get(:state_data, %{}) |> Map.get(:chat_history, [])
        params = %{website_urls: website_urls(text, previous)}
        {:ok, key, Map.update(routing, :params, params, &Map.merge(&1, params))}

      result ->
        result
    end
  end

  @doc "Adds recent turns to the plain chat prompt and uses Spectre's generation service."
  @spec generate(map(), map(), keyword()) :: term()
  def generate(%{prompt: :chat} = request, %{history: history, interaction: current} = ctx, opts) do
    turns = history |> Enum.reject(&(&1.id == current)) |> recent_turns()
    request = %{request | assigns: Map.put(request.assigns, :recent_turns, turns)}
    Services.generate(request, ctx, opts)
  end

  def generate(request, ctx, opts), do: Services.generate(request, ctx, opts)

  @doc "Returns a bounded chronological view of the recent messages."
  @spec recent_turns([map()]) :: [map()]
  def recent_turns(history) do
    history
    |> Enum.take(-@turn_limit)
    |> Enum.map(fn %{user: user, assistant: assistant} ->
      %{
        user: String.slice(user, 0, @message_limit),
        assistant: String.slice(assistant, 0, @message_limit)
      }
    end)
  end

  defp website_urls(text, previous) do
    case IntentClassifier.urls(text) do
      [] ->
        previous
        |> Enum.take(-@turn_limit)
        |> Enum.flat_map(fn %{user: message} -> IntentClassifier.urls(message) end)
        |> Enum.uniq()

      urls ->
        urls
    end
  end
end
