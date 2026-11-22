if Code.ensure_loaded?(Spectre.Integration) and Code.ensure_loaded?(Spectre.Directive.Activity) do
  defmodule DemoSpectre.DirectiveMissionTest do
    use ExUnit.Case, async: false

    alias DemoSpectre.{Events, Model, Session}
    alias Swoosh.Adapters.Local.Storage.Memory

    @studio "http://127.0.0.1:4002/fixtures/studio"
    @empty "http://127.0.0.1:4002/fixtures/no-email"
    @timeout 15_000

    setup do
      session = start_supervised!({Session, self()})
      %{id: id, domain: domain} = Session.info(session)
      :ok = Phoenix.PubSub.subscribe(DemoSpectre.PubSub, Events.topic(id))
      %{session: session, id: id, domain: domain, deliveries: length(Memory.all())}
    end

    test "a second GAM approval delivers the exact model draft once", demo do
      stub_openrouter()
      subject = "Progetto sulla ceramica locale"
      body = "Buongiorno, vorrei discutere di un progetto sulle ceramiche del territorio."
      recipient = "hello@atelier.example"
      test_pid = self()

      expect_model(
        Jason.encode!(%{
          "kind" => "invoke",
          "target" => "analyse_site",
          "args" => %{"url" => @studio}
        }),
        [@studio]
      )

      Req.Test.expect(__MODULE__, fn conn ->
        {prompt, conn} = model_prompt(conn)
        assert prompt =~ recipient
        {:ok, reply} = Model.deterministic(prompt)

        assert %{"kind" => "invoke", "target" => "save_draft", "args" => args} =
                 Jason.decode!(reply)

        args = %{args | "subject" => subject, "body" => body}

        model_reply(
          conn,
          Jason.encode!(%{"kind" => "invoke", "target" => "save_draft", "args" => args})
        )
      end)

      Req.Test.stub(__MODULE__, fn conn ->
        send(test_pid, :unexpected_model_request)
        Plug.Conn.send_resp(conn, 500, "unexpected model request")
      end)

      activity = start_mission(demo.session, "invia", @studio)
      assert_receive {:demo_event, %{kind: :tool, data: %{tool: :lens}}}, @timeout

      save = pending(demo.session, activity, ["save_draft", recipient, subject, body])
      assert {:ok, status} = Session.input(demo.session, "status")
      assert_receive {:agent_event, {:response, ^status, "Agente disponibile" <> _, _}}, 5_000
      assert length(Memory.all()) == demo.deliveries

      assert {:ok, _} = Session.decide(demo.session, nil, save, :confirm)
      assert_receive {:demo_event, %{kind: :tool, data: %{tool: :kinetic}}}, @timeout

      assert_receive {:demo_event, %{kind: :draft, data: %{to: ^recipient, storage_ref: draft}}},
                     @timeout

      assert %{"to" => ^recipient, "subject" => ^subject, "body" => ^body} = saved_draft(draft)

      send_ref = pending(demo.session, activity, ["send_draft", recipient, subject, body])
      refute send_ref == save
      assert length(Memory.all()) == demo.deliveries

      assert {:ok, _} = Session.decide(demo.session, nil, send_ref, :confirm)
      assert_receive {:demo_event, %{kind: :effect, data: %{class: "demo.email"}}}, @timeout
      assert completed(activity) == "Email consegnata alla casella di sviluppo."

      assert {:error, _} = Session.decide(demo.session, nil, send_ref, :confirm)

      assert [%{text_body: ^body, to: [{_, ^recipient}]}] =
               Enum.filter(Memory.all(), &(&1.subject == subject))

      assert length(Memory.all()) == demo.deliveries + 1
      refute_received :unexpected_model_request
      refute_received {:presentation, _}
      refute_received {:demo_event, %{kind: :effect, data: %{class: "demo.email"}}}
      assert {:ok, %{revision: revision}} = DemoSpectre.History.head(demo.domain)
      assert revision > 0
    end

    test "a URL followed by salva bozza saves a draft without delivering it", demo do
      activity = start_mission_command(demo.session, "#{@studio} salva bozza")
      ref = pending(demo.session, activity)
      assert {:ok, _} = Session.decide(demo.session, nil, ref, :confirm)

      assert_receive {:demo_event, %{kind: :draft, data: %{storage_ref: storage_ref}}}, @timeout
      assert saved_draft(storage_ref)["to"] == "hello@atelier.example"
      completed(activity)

      refute_received {:presentation, _}
      assert length(Memory.all()) == demo.deliveries
    end

    test "chat remembers recent turns and starts a draft mission for the previously named site",
         demo do
      stub_openrouter()

      introduction = "Il mio progetto si chiama Aurora. Il sito è #{@studio}."
      acknowledgment = "Piacere di conoscere il progetto Aurora."
      question = "Ti ricordi come si chiama il mio progetto?"
      answer = "Il tuo progetto si chiama Aurora."
      request = "Ora prepara una bozza per il sito di cui parlavamo, senza inviarla."

      expect_model("unrecognized_label", [introduction])
      expect_model(acknowledgment, [introduction])
      assert {:ok, intro} = Session.input(demo.session, introduction)
      assert_receive {:agent_event, {:response, ^intro, ^acknowledgment, _}}, @timeout

      expect_model("other", [introduction, acknowledgment, question])
      expect_model(answer, [introduction, acknowledgment, question])
      assert {:ok, follow_up} = Session.input(demo.session, question)
      assert_receive {:agent_event, {:response, ^follow_up, ^answer, _}}, @timeout

      expect_model("website_draft", [@studio, request])

      Req.Test.stub(__MODULE__, fn conn ->
        {prompt, conn} = model_prompt(conn)
        assert prompt =~ "DIRECTIVE_INPUT_JSON:"
        {:ok, decision} = Model.deterministic(prompt)
        model_reply(conn, decision)
      end)

      activity = start_mission_command(demo.session, request)
      assert_receive {:demo_event, %{kind: :tool, data: %{tool: :lens}}}, @timeout
      ref = pending(demo.session, activity, ["save_draft", "hello@atelier.example"])
      assert {:ok, _} = Session.decide(demo.session, nil, ref, :reject)
      completed(activity)
      assert length(Memory.all()) == demo.deliveries
    end

    test "rejecting delivery leaves the saved draft available without sending it", demo do
      activity = start_mission(demo.session, "invia", @studio)
      save = pending(demo.session, activity)
      assert {:ok, _} = Session.decide(demo.session, nil, save, :confirm)
      assert_receive {:demo_event, %{kind: :draft, data: %{storage_ref: storage_ref}}}, @timeout

      delivery = pending(demo.session, activity)
      assert {:ok, _} = Session.decide(demo.session, nil, delivery, :reject)
      completed(activity)

      assert saved_draft(storage_ref)["to"] == "hello@atelier.example"
      assert length(Memory.all()) == demo.deliveries
    end

    test "no contact on the real page leaves drafts and deliveries empty", demo do
      activity = start_mission(demo.session, "invia", @empty)
      assert_receive {:demo_event, %{kind: :tool, data: %{tool: :lens}}}, @timeout
      assert "Pagina analizzata" <> _ = completed(activity)

      refute_received {:presentation, _}
      refute_received {:demo_event, %{kind: :draft}}
      assert length(Memory.all()) == demo.deliveries
    end

    defp start_mission(session, mode, url),
      do: start_mission_command(session, "missione #{mode} #{url}")

    defp start_mission_command(session, command) do
      assert {:ok, _} = Session.input(session, command)
      assert_receive {:agent_event, {:activity, %{ref: ref}, :started}}, @timeout

      %{agent: agent} = Session.info(session)
      %{activity_connection: {owner, _}} = :sys.get_state(agent)

      [{pid, _}] =
        Registry.lookup(Spectre.Server.Registry, {Spectre.Server.Activities, owner, ref})

      %{ref: ref, pid: pid, monitor: Process.monitor(pid)}
    end

    defp pending(session, %{ref: activity}, material \\ []) do
      assert_receive {:presentation, %{"presentation_ref" => ref, "rendered_payload" => payload}},
                     @timeout

      Enum.each(material, fn fragment -> assert payload =~ fragment end)
      assert :ok = Session.presented(session, ref)
      assert_receive {:agent_event, {:activity, %{ref: ^activity}, {:pending, ^ref}}}, @timeout
      ref
    end

    defp completed(%{ref: activity, pid: pid, monitor: monitor}) do
      assert_receive {:agent_event, {:activity, %{ref: ^activity}, terminal}}
                     when elem(terminal, 0) in [:completed, :failed],
                     @timeout

      assert {:completed, %{result: result}} = terminal
      assert_receive {:DOWN, ^monitor, :process, ^pid, :normal}, @timeout
      result
    end

    defp stub_openrouter do
      variables = ~w(OPENROUTER_API_KEY OPENROUTER_MODEL)
      original_env = Map.take(System.get_env(), variables)
      original_opts = Req.default_options()
      original_mode = Application.fetch_env(:demo_spectre, :model_mode)

      on_exit(fn ->
        Enum.each(variables, &System.delete_env/1)
        System.put_env(original_env)
        Req.default_options(original_opts)
        Req.Test.set_req_test_to_private()

        case original_mode do
          {:ok, mode} -> Application.put_env(:demo_spectre, :model_mode, mode)
          :error -> Application.delete_env(:demo_spectre, :model_mode)
        end
      end)

      Req.Test.set_req_test_to_shared()
      Req.Test.verify_on_exit!()
      Req.default_options(Keyword.put(original_opts, :plug, {Req.Test, __MODULE__}))
      Application.put_env(:demo_spectre, :model_mode, :openrouter)
      System.put_env(%{"OPENROUTER_API_KEY" => "test-key", "OPENROUTER_MODEL" => "test-model"})
    end

    defp expect_model(text, required_prompt_text) do
      Req.Test.expect(__MODULE__, fn conn ->
        {prompt, conn} = model_prompt(conn)
        Enum.each(required_prompt_text, fn fragment -> assert prompt =~ fragment end)
        model_reply(conn, text)
      end)
    end

    defp model_prompt(conn) do
      assert conn.request_path == "/api/v1/chat/completions"
      assert %{"model" => "test-model", "messages" => [%{"content" => prompt}]} = conn.body_params
      {prompt, conn}
    end

    defp model_reply(conn, text) do
      Req.Test.json(conn, %{"choices" => [%{"message" => %{"content" => text}}]})
    end

    defp saved_draft(reference) do
      path = Path.join([Application.fetch_env!(:demo_spectre, :data_root), "drafts", reference])
      path |> File.read!() |> Jason.decode!()
    end
  end
end
