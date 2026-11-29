defmodule DemoSpectre.WebsiteRoutingTest do
  use ExUnit.Case, async: true

  alias DemoSpectre.{Agent, IntentClassifier}
  alias Spectre.Prompt
  alias Spectre.Server.Router

  @url "https://elchemista.com/en?ref=Demo"

  test "website commands route to Directive and retain the exact URL" do
    for {text, action, url} <- [
          {"https://elchemista.com/en salva bozza", "salva bozza", "https://elchemista.com/en"},
          {"Salva una bozza per #{@url}", "Salva una bozza", @url},
          {"#{@url} salva e invia", "salva e invia", @url},
          {"invia #{@url}", "invia", @url},
          {"missione bozza #{@url}", "bozza", @url},
          {"missione invia #{@url}", "invia", @url}
        ] do
      assert {:ok, {:missions, :website}, %{route: %{rule: %{regex: patterns}}}} =
               Router.route(Agent, text)

      assert %{"action" => ^action, "url" => ^url} =
               Enum.find_value(patterns, &Regex.named_captures(&1, text))
    end
  end

  test "a bare link still routes to the Outreach Activity" do
    assert {:ok, {{{:activity_mount, :outreach}, :outreach}, :new_link}, _} =
             Router.route(Agent, @url)
  end

  test "natural-language requests reach the classifier and route by its label" do
    cases = [
      {"https://elchemista.com/en cerca e crea una bozza", :website_draft},
      {"Cerca i contatti su #{@url} e scrivi una bozza da rivedere.", :website_draft},
      {"Per favore trova i contatti su #{@url} e preparane una prima Email.", :website_draft},
      {"Analizza #{@url}, prepara un messaggio e mandalo al contatto trovato.",
       :website_delivery},
      {"Prepara una bozza per #{@url}, ma non inviare nulla.", :website_draft},
      {"Che tempo fa domani?", :other}
    ]

    for {text, label} <- cases do
      flow = if label == :other, do: :conversation, else: :missions

      assert {:ok, {^flow, ^label}, %{route: %{strategy: :llm_classifier}}} =
               route_with_classifier(text, label)

      assert_receive {:classifier_prompt, prompt}
      assert prompt =~ Prompt.data(text)
    end
  end

  test "URL extraction preserves the user's URL and identifies ambiguous requests" do
    assert IntentClassifier.urls("Analizza (#{@url}), poi prepara un messaggio.") == [@url]
    assert IntentClassifier.urls("Elchemista ha un bel sito, vero?") == []

    assert IntentClassifier.urls("Confronta #{@url} con https://example.com/.") == [
             @url,
             "https://example.com/"
           ]
  end

  defp route_with_classifier(text, label) do
    test = self()

    reply = fn prompt, _opts ->
      send(test, {:classifier_prompt, prompt})
      {:ok, Atom.to_string(label)}
    end

    classifier = Agent.__spectre_config__() |> Keyword.fetch!(:classifier)

    Router.route(Agent, text,
      spectre_agent: nil,
      classifier: Keyword.put(classifier, :adapter, reply)
    )
  end
end
