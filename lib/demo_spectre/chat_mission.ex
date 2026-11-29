defmodule DemoSpectre.ChatMission do
  @moduledoc "Deterministic conversation and planning decisions for local missions."

  @behaviour Spectre.LLM

  @impl true
  def complete(prompt, _options) do
    [_, data] = String.split(prompt, "DIRECTIVE_CHAT_JSON:\n", parts: 2)
    %{"message" => message, "missions" => missions} = Jason.decode!(data)
    intent = decision(String.trim(message), missions)
    Jason.encode(intent)
  end

  defp decision(text, missions) do
    cond do
      Regex.match?(~r/^(?:rilancia|riprova|riavvia)(?:\s|$)/iu, text) ->
        targeted("retry", text, Enum.filter(missions, &(&1["status"] == "failed")))

      match =
          Regex.run(
            ~r/^(?:nuova missione|(?:crea|avvia|pianifica) (?:una |un[’']?)?(?:missione|attività)|il tuo obiettivo è|missione:)\s*[:\-]?\s*(.+)$/isu,
            text
          ) ->
        %{"action" => "start", "goal" => List.last(match)}

      Regex.match?(~r/^(?:stato (?:della )?missione|mostra (?:il )?piano)\b/iu, text) or
          (missions != [] and Regex.match?(~r/^come procede(?:\?|$| (?:la )?missione)/iu, text)) ->
        targeted("status", text, missions)

      match =
          Regex.run(
            ~r/^(?:modifica|aggiorna|rivedi)(?: (?:la )?missione)?\s*[:\-]?\s+(.+)$/isu,
            text
          ) ->
        Map.put(targeted("edit", text, missions), "change", List.last(match))

      Regex.match?(~r/^(?:ferma(?:ti| (?:la )?missione)?|annulla (?:la )?missione)\b/iu, text) ->
        targeted("stop", text, missions)

      Regex.match?(~r/^(?:organizza|pianifica|confronta|prepara un piano per)\s+/iu, text) and
          not String.contains?(text, "://") ->
        %{"action" => "start", "goal" => text}

      true ->
        %{"action" => "pass"}
    end
  end

  defp targeted(action, text, missions) do
    explicit_ref = Regex.run(~r/\b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b/i, text)

    matches =
      Enum.filter(missions, fn mission ->
        title = mission["label"]
        is_binary(title) and String.contains?(String.downcase(text), String.downcase(title))
      end)

    ref =
      case {explicit_ref, matches} do
        {[uuid], _} -> String.downcase(uuid)
        {nil, [mission]} -> mission["ref"]
        _ -> nil
      end

    %{"action" => action, "ref" => ref}
  end

  def next(%{"mission" => %{"goal" => goal}, "plan" => %{"steps" => []}}) do
    steps = goal |> String.split(~r/\s+(?:e poi|poi|quindi)\s+/iu, trim: true)

    %{
      "kind" => "propose_plan",
      "plan" =>
        Enum.with_index(steps, 1)
        |> Enum.map(fn {title, i} -> %{"id" => "step-#{i}", "title" => title} end)
    }
  end

  def next(%{
        "mission" => %{"goal" => goal},
        "information" => info,
        "step" => step,
        "plan" => plan
      }) do
    revision =
      Enum.find_value(Enum.reverse(info), fn item ->
        if item["source"] == "revision", do: get_in(item, ["content", "revision"])
      end)

    answer = Enum.find(Enum.reverse(info), &match?(["answer", _], &1["source"]))

    cond do
      is_binary(revision) and not Enum.any?(plan["steps"], &(&1["title"] == revision)) ->
        %{
          "kind" => "propose_patch",
          "patch" => %{
            "base_version" => plan["version"],
            "reason" => revision,
            "operations" => [
              %{
                "op" => "add",
                "step" => %{"id" => "revision-#{plan["version"]}", "title" => revision}
              }
            ]
          }
        }

      answer ->
        %{
          "kind" => "complete_mission",
          "result" =>
            Enum.join(Enum.reject([goal, revision, answer["content"]], &is_nil/1), " — ")
        }

      true ->
        %{
          "kind" => "ask",
          "question" =>
            "Per «#{revision || (step && step["title"]) || goal}», quale risultato vuoi ottenere?"
        }
    end
  end
end
