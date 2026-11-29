defmodule DemoSpectre.HistoryTest do
  use ExUnit.Case, async: false
  alias DemoSpectre.{Events, History, Repo, Session}
  alias Spectre.GAM.History, as: GAMHistory
  alias Spectre.GAM.Projection
  alias Spectre.Ledger.ServerStore

  test "reads a pre-ExGAM PostgreSQL projection row using its original wire tags" do
    # Captured event_metadata row from the demo's November 17 PostgreSQL archive.
    bytes =
      Base.decode64!(
        """
        U1BDVgEjAAAAKEVsaXhpci5TcGVjdHJlLkdBTS5Eb21haW4uRXZlbnQuTWV0YWRhdGEiAAAAAxMA
        AAAIYmF0Y2hfaWQSAAAAJDAxYTFlOTE1LTM0MzAtN2Q3Ni05MmVkLTA1ODkyN2UyMzY1YxMAAAAI
        cmV2aXNpb24QAAAAAjMyEwAAAAtyZWNvcmRlZF9hdBAAAAANMTc5NDkxMTg0MzI2Nw==
        """,
        ignore: :whitespace
      )

    assert {:ok,
            %{
              batch_id: "01a1e915-3430-7d76-92ed-058927e2365c",
              revision: 32,
              recorded_at: 1_794_911_843_267
            }} = Projection.decode(bytes)

    unknown = :binary.replace(bytes, "Event.Metadata", "Event.UnknownX")
    assert {:error, {:disallowed_canonical_struct, _, _}} = Projection.decode(unknown)
  end

  test "a consented Activity operation can be queried and replayed from PostgreSQL after Session shutdown" do
    session = start_supervised!({Session, self()})
    info = Session.info(session)
    Phoenix.PubSub.subscribe(DemoSpectre.PubSub, Events.topic(info.id))

    assert {:ok, _} = Session.input(session, "hello")
    assert_receive {:presentation, show}, 5_000
    assert :ok = Session.presented(session, show["presentation_ref"])

    assert_receive {:agent_event,
                    {:activity, %{type: {:mount, :knowledge}, key: :knowledge},
                     {:output, {:pending, _, _id}}}},
                   5_000

    assert {:ok, _} = Session.decide(session, :knowledge, show["presentation_ref"], :confirm)

    assert_receive {:demo_event, %{kind: :effect, data: %{class: "demo.log", ref: act_ref}}},
                   5_000

    assert_receive {:agent_event,
                    {:activity, %{type: {:mount, :knowledge}, key: :knowledge},
                     {:output, {:response, _, _, _}}}},
                   5_000

    monitor = Process.monitor(session)
    :ok = stop_supervised(Session)
    assert_receive {:DOWN, ^monitor, :process, ^session, _}, 5_000

    assert {:ok, head} = History.head(info.domain)
    assert head.revision > 1
    assert {:ok, count} = History.verify(info.domain)
    assert count == head.revision
    [first] = History.batches(info.domain, 0, 1)
    [second] = History.batches(info.domain, first.last_revision, 1)
    assert second.first_revision == first.last_revision + 1
    assert first.domain_ref == info.domain
    assert second.domain_ref == info.domain
    refute Map.has_key?(first, :encoded_entries)
    assert [] = History.batches(info.domain, head.revision)

    assert {:ok, batch} = GAMHistory.read_batch(History.store(), info.domain, 1)
    assert {:ok, _} = GAMHistory.verify_snapshot(batch)
    assert batch.revision == first.last_revision
    assert {:ok, snapshot} = GAMHistory.load(History.store(), info.domain, [])
    assert {:ok, projection} = GAMHistory.replay(snapshot)
    assert projection.revision == head.revision
    assert %{class: "demo.log"} = projection.acts[act_ref]
    assert Enum.any?(projection.outcomes, fn {_, outcome} -> outcome.status == :succeeded end)

    assert {:ok, act} = History.record(info.domain, :acts, act_ref)
    assert act == projection.acts[act_ref]
    assert {:ok, metadata} = History.record(info.domain, :domain, :metadata)
    assert metadata.domain_ref == info.domain
    assert metadata.revision == head.revision
    assert metadata.catalog.genesis == projection.catalog.genesis
    assert {:ok, [{_, outcome}], _cursor} = History.records(info.domain, :outcomes, limit: 1)
    assert projection.outcomes[outcome.ref] == outcome
    assert :not_found = History.record(info.domain, :acts, "missing")

    # A new adapter owner reads the existing checkpoint; the Session kept no
    # independent file-backed authority or coordination store.
    store = start_supervised!({ServerStore, backend: :postgres, repo: Repo})
    assert {:ok, %{value: checkpoint}} = ServerStore.fetch(store, {:managed_agent, info.domain})
    assert {:ok, saved} = Spectre.Server.Checkpoint.decode_snapshot(checkpoint)
    assert saved.agent == DemoSpectre.Agent

    root = Application.fetch_env!(:demo_spectre, :data_root)
    refute File.exists?(Path.join(root, info.id <> ".gam"))
    refute File.exists?(Path.join(root, info.id <> ".ledger"))
  end

  test "sessions share the Repo while their authority and checkpoint keys remain distinct" do
    one = start_supervised!({Session, self()}, id: :one) |> Session.info()
    two = start_supervised!({Session, self()}, id: :two) |> Session.info()
    refute one.domain == two.domain
    store = start_supervised!({ServerStore, backend: :postgres, repo: Repo})

    for session <- [one, two] do
      assert {:ok, %{revision: revision}} = History.head(session.domain)
      assert revision > 0
      assert Enum.all?(History.batches(session.domain), &(&1.domain_ref == session.domain))
      assert {:ok, _} = ServerStore.fetch(store, {:managed_agent, session.domain})
    end

    assert :not_found = History.head("demo:missing")
    assert :not_found = History.verify("demo:missing")
    assert [] = History.batches("demo:missing' OR '1'='1")
    assert_raise ArgumentError, fn -> History.batches(one.domain, 0, 101) end
    assert_raise ArgumentError, fn -> History.batches(one.domain, -1) end
  end

  @tag :tmp_dir
  test "application payload storage keeps private content outside GAM and coordination SQL", %{
    tmp_dir: directory
  } do
    previous = Application.get_env(:demo_spectre, :payload_store)
    config = {DemoSpectre.Payloads, directory: directory}
    Application.put_env(:demo_spectre, :payload_store, config)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:demo_spectre, :payload_store, previous),
        else: Application.delete_env(:demo_spectre, :payload_store)
    end)

    canary = "private-payload-#{System.unique_integer([:positive])}@example.invalid"
    session = start_supervised!({Session, self()})
    info = Session.info(session)
    Phoenix.PubSub.subscribe(DemoSpectre.PubSub, Events.topic(info.id))
    assert {:ok, _} = Session.input(session, "ricorda " <> canary)
    assert_receive {:presentation, show}, 5_000
    assert :ok = Session.presented(session, show["presentation_ref"])

    assert_receive {:agent_event,
                    {:activity, %{type: {:mount, :knowledge}, key: :knowledge},
                     {:output, {:pending, _, _}}}},
                   5_000

    assert {:ok, _} = Session.decide(session, :knowledge, show["presentation_ref"], :confirm)

    assert_receive {:demo_event, %{kind: :effect, data: %{class: "demo.memory", ref: act_ref}}},
                   5_000

    assert_receive {:agent_event,
                    {:activity, %{type: {:mount, :knowledge}, key: :knowledge},
                     {:output, {:response, _, _, _}}}},
                   5_000

    monitor = Process.monitor(session)
    :ok = stop_supervised(Session)
    assert_receive {:DOWN, ^monitor, :process, ^session, _}, 5_000

    for {table, column} <- [
          {"spectre_gam_batches", "encoded_entries"},
          {"spectre_gam_projection_rows", "value"},
          {"spectre_server_store", "value"}
        ] do
      assert %{rows: [[0]]} =
               Ecto.Adapters.SQL.query!(
                 Repo,
                 "SELECT count(*) FROM #{table} WHERE position($1::bytea in #{column}) > 0",
                 [canary],
                 log: false
               )
    end

    assert Enum.any?(File.ls!(directory), fn reference ->
             {:ok, bytes} = DemoSpectre.Payloads.fetch(reference, %{}, directory: directory)
             :binary.match(bytes, canary) != :nomatch
           end)

    assert {:ok, count} = History.verify(info.domain)
    assert count > 0
    assert {:ok, %{class: "demo.memory"}} = History.record(info.domain, :acts, act_ref)
    verify_in_fresh_vm(info.domain, count)

    store = start_supervised!({ServerStore, backend: :postgres, repo: Repo})
    key = {:managed_agent, info.domain}
    assert {:ok, %{value: checkpoint}} = ServerStore.fetch(store, key)

    assert {:ok, %{format: "spectre/payload-checkpoint"}} =
             Spectre.Server.Checkpoint.decode_snapshot(checkpoint)

    assert {:ok, saved} =
             Spectre.Server.Checkpoint.decode_snapshot(checkpoint,
               checkpoint: {ServerStore, store, key},
               payload_store: config
             )

    assert saved.agent == DemoSpectre.Agent
    assert Enum.any?(saved.history, &String.contains?(&1.user, canary))
  end

  defp verify_in_fresh_vm(domain, expected_count) do
    # A running Session has already loaded satellite schemas. A separate VM
    # exercises administrative reads without those atoms or live agent state.
    script = """
    Logger.configure(level: :error)
    Config.Reader.read!("config/runtime.exs", env: :test) |> Application.put_all_env()
    {:ok, _} = Application.ensure_all_started(:ecto_sql)
    {:ok, _} = Application.ensure_all_started(:postgrex)
    {:ok, _} = DemoSpectre.Repo.start_link()
    [domain] = System.argv()
    {:ok, count} = DemoSpectre.History.verify(domain)
    {:ok, [_ | _], _} = DemoSpectre.History.records(domain, :acts, limit: 1)
    false = Enum.any?(Application.started_applications(), fn {app, _, _} ->
      app in [:demo_spectre, :spectre]
    end)
    IO.puts("verified: " <> Integer.to_string(count))
    """

    paths = Enum.flat_map(:code.get_path(), &["-pa", List.to_string(&1)])

    {output, status} =
      System.cmd(System.find_executable("elixir"), paths ++ ["-e", script, domain],
        env: [{"ERL_FLAGS", "+S 2:2"}],
        stderr_to_stdout: true
      )

    assert status == 0, output
    assert output =~ "verified: #{expected_count}"
  end
end
