defmodule DemoSpectre.Model do
  @moduledoc "Deterministic provider by default; optional OpenRouter configuration is read at runtime."
  @doc "Completes the rendered prompt through the selected demo mode."
  @spec complete(String.t(), keyword()) :: {:ok, String.t()} | {:error, term()}
  def complete(prompt, opts) do
    case Application.get_env(:demo_spectre, :model_mode, :deterministic) do
      :deterministic -> complete_offline(prompt, Keyword.get(opts, :purpose))
      :openrouter -> DemoSpectre.OpenRouter.complete(prompt, opts)
    end
  end

  defp complete_offline(_prompt, :classifier), do: {:error, :classifier_disabled_offline}
  defp complete_offline(_prompt, :chat), do: {:error, :chat_disabled_offline}
  defp complete_offline(prompt, _purpose), do: deterministic(prompt)

  @doc "Creates Action Language only after the page context has been supplied."
  @spec deterministic(String.t()) :: {:ok, String.t()} | {:error, atom()}
  def deterministic("DEMO_LOG_HELLO" <> _rest),
    do:
      {:ok,
       "Propongo di scrivere hello nel log. Attendo conferma. <al>LOG HELLO MESSAGE=\"hello\"</al>"}

  def deterministic(prompt) do
    case String.split(prompt, "DIRECTIVE_INPUT_JSON:", parts: 2) do
      [_, data] -> DemoSpectre.OutreachMission.deterministic(data)
      [_] -> outreach_reply(prompt)
    end
  end

  defp outreach_reply(prompt) do
    case Regex.run(~r/CONTACT_EMAIL=([^\s]+)/, prompt, capture: :all_but_first) do
      [email] ->
        body = "Ciao, ho visitato il vostro sito. Mi piacerebbe conoscere i vostri progetti."

        {:ok,
         "Ho trovato il contatto e preparato un messaggio. Attendo la tua conferma prima di inviarlo.\n" <>
           "<al>SEND EMAIL TO=" <>
           Jason.encode!(email) <> " BODY=" <> Jason.encode!(body) <> "</al>"}

      _ ->
        {:error, :contact_missing}
    end
  end
end
