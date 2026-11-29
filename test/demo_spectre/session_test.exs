defmodule DemoSpectre.SessionTest do
  use ExUnit.Case, async: false
  alias DemoSpectre.{Session, Events}
  alias Spectre.Server

  setup do
    session = start_supervised!({Session, self()})
    info = Session.info(session)
    Phoenix.PubSub.subscribe(DemoSpectre.PubSub, Events.topic(info.id))
    %{session: session, agent: info.agent, id: info.id}
  end

  test "real browser, model stream, Kinetic and two separate GAM consents", c do
    {:ok, _} = Server.input(c.agent, "http://127.0.0.1:4002/fixtures/studio")
    assert_receive {:demo_event, %{kind: :tool, data: %{tool: :lens, result: page}}}, 15_000
    assert is_binary(page)

    assert_receive {:agent_event,
                    {:activity, %{type: {:mount, :outreach}, key: :outreach},
                     {:output, {:preview, _, _, _}}}},
                   15_000

    pending = shown_pending(c, :outreach)
    assert pending.operation == {{:activity_mount, :outreach}, :kinetic, :send_email}

    refute Enum.any?(
             Events.history(c.id),
             &(&1.kind == :effect and &1.data.class == "demo.email")
           )

    {:ok, status} = Server.input(c.agent, "status")
    assert_receive {:agent_event, {:response, ^status, _, _}}, 3000
    # A second Activity may await its own consent without capturing the first one.
    {:ok, _} = Server.input(c.agent, "ricorda Una seconda richiesta indipendente.")
    other = shown_pending(c, :knowledge)

    assert {:ok, _} =
             Session.decide(c.session, :knowledge, other.presentation.ref, :reject)

    assert_receive {:agent_event,
                    {:activity, %{type: {:mount, :knowledge}, key: :knowledge},
                     {:output, {:response, _, "Richiesta chiusa" <> _, _}}}},
                   5000

    confirm(c, :outreach, pending)

    assert_receive {:demo_event,
                    %{
                      kind: :effect,
                      data: %{class: "demo.email", result: %{to: "hello@atelier.example"}}
                    }},
                   10_000

    save = shown_pending(c, :outreach)
    assert save.operation == :save_report

    refute Enum.any?(
             Events.history(c.id),
             &(&1.kind == :effect and &1.data.class == "demo.memory")
           )

    confirm(c, :outreach, save)
    assert_receive {:demo_event, %{kind: :effect, data: %{class: "demo.memory"}}}, 10_000

    assert_receive {:agent_event,
                    {:activity, %{type: {:mount, :outreach}, key: :outreach},
                     {:output, {:response, _, "Risultato salvato" <> _, _}}}},
                   10_000

    {:ok, _} = Server.input(c.agent, "memoria")

    assert_receive {:agent_event,
                    {:activity, %{type: {:mount, :knowledge}, key: :knowledge},
                     {:output, {:response, _, text, _}}}},
                   10_000

    assert text =~ "hello@atelier.example"
    {:ok, _} = Server.input(c.agent, "diagnostica")

    assert_receive {:agent_event,
                    {:activity, %{type: {:mount, :knowledge}, key: :knowledge},
                     {:output, {:response, _, "Diagnostica completata" <> _, _}}}},
                   10_000

    {:ok, _} = Server.input(c.agent, "http://127.0.0.1:4002/fixtures/studio")

    assert_receive {:agent_event,
                    {:activity, %{type: {:mount, :outreach}, key: :outreach},
                     {:output, {:response, _, "Questo sito risulta già contattato" <> _, _}}}},
                   5000

    assert Enum.count(
             Events.history(c.id),
             &(&1.kind == :effect and &1.data.class == "demo.email")
           ) == 1

    snapshot = Session.snapshot(c.session)
    assert snapshot.gam.counts.outcomes >= 4

    assert Enum.any?(
             all_records(c.session, snapshot.gam),
             &(inspect(&1) =~ "spectre_activity_mount_invocation")
           )

    assert snapshot.activity_mounts.outreach.pid != snapshot.activity_mounts.knowledge.pid

    for tool <- [:lens, :kinetic, :mnemonic, :prism, :beam, :directive, :pulse, :ledger, :lab] do
      assert Enum.any?(Events.history(c.id), &(&1.kind == :tool and &1.data.tool == tool)),
             inspect(tool)
    end
  end

  test "parallel pending requests cannot confirm each other and rejection writes nothing", c do
    {:ok, _} = Server.input(c.agent, "ricorda Solo una nota dimostrativa.")
    pending = shown_pending(c, :knowledge)

    assert {:error, :stale_pending} =
             Server.input(c.agent, "confermo",
               activity: :outreach,
               pending: {pending.id, pending.revision}
             )

    assert {:ok, _} =
             Session.decide(c.session, :knowledge, pending.presentation.ref, :reject)

    assert_receive {:agent_event,
                    {:activity, %{type: {:mount, :knowledge}, key: :knowledge},
                     {:output, {:response, _, "Richiesta chiusa" <> _, _}}}},
                   5000

    refute Enum.any?(
             Events.history(c.id),
             &(&1.kind == :effect and &1.data.class == "demo.memory")
           )

    assert {:error, :stale_pending} =
             Server.input(c.agent, "confermo",
               activity: :knowledge,
               pending: {pending.id, pending.revision}
             )
  end

  test "a page without email never proposes a send", c do
    {:ok, _} = Server.input(c.agent, "http://127.0.0.1:4002/fixtures/no-email")

    assert_receive {:agent_event,
                    {:activity, %{type: {:mount, :outreach}, key: :outreach},
                     {:output, {:response, _, "La pagina non contiene" <> _, _}}}},
                   15_000

    assert Session.snapshot(c.session).gam.counts.acts == 0
  end

  test "topic changes close the Activity intention through audited GAM lifecycle", c do
    {:ok, _} = Server.input(c.agent, "ricorda Questa nota non deve essere salvata.")
    pending = shown_pending(c, :knowledge)
    {:ok, _} = Server.input(c.agent, "altro argomento", activity: :knowledge)

    assert_receive {:agent_event,
                    {:activity, %{type: {:mount, :knowledge}, key: :knowledge},
                     {:output, {:response, _, "Richiesta chiusa" <> _, _}}}},
                   5000

    assert {:error, :stale_pending} =
             Server.input(c.agent, "confermo",
               activity: :knowledge,
               pending: {pending.id, pending.revision}
             )

    snapshot = Session.snapshot(c.session)
    assert Enum.any?(all_records(c.session, snapshot.gam), &(inspect(&1) =~ "topic_changed"))

    refute Enum.any?(
             all_records(c.session, snapshot.gam),
             &(Map.get(&1, :class) == "demo.memory")
           )
  end

  test "Beam delivery requires consent and native OTP callbacks remain available", c do
    {:ok, _} = Server.input(c.agent, "notifica")
    pending = shown_pending(c, :knowledge)
    confirm(c, :knowledge, pending)
    assert_receive {:demo_event, %{kind: :effect, data: %{class: "demo.beam"}}}, 5000
    {:ok, activity_mount} = Server.activity_server(c.agent, :knowledge)
    send(activity_mount, :refresh)

    assert_receive {:agent_event,
                    {:activity, %{type: {:mount, :knowledge}, key: :knowledge},
                     {:output, {:response, _, "Refresh ricevuto" <> _, _}}}},
                   5000
  end

  test "another process cannot acknowledge or approve this UI owner's presentation", c do
    {:ok, _} = Server.input(c.agent, "ricorda Questa nota richiede il proprietario della UI.")
    assert_receive {:presentation, show}, 10_000
    ref = show["presentation_ref"]

    task = Task.async(fn -> Session.snapshot(c.session) end)
    assert {:error, :unauthorized_transport} = Task.await(task)
    task = Task.async(fn -> Session.gam_page(c.session, nil) end)
    assert {:error, :unauthorized_transport} = Task.await(task)

    task = Task.async(fn -> Session.presented(c.session, ref) end)
    assert {:error, :unauthorized_transport} = Task.await(task)
    assert :ok = Session.presented(c.session, ref)

    assert_receive {:agent_event,
                    {:activity, %{type: {:mount, :knowledge}, key: :knowledge},
                     {:output, {:pending, _, _}}}},
                   10_000

    task = Task.async(fn -> Session.decide(c.session, :knowledge, ref, :confirm) end)
    assert {:error, :unauthorized_transport} = Task.await(task)
    refute Enum.any?(Events.history(c.id), &(&1.kind == :effect))
    assert {:ok, _} = Session.decide(c.session, :knowledge, ref, :reject)
  end

  test "a custom pending callback can confirm actual input from its UI owner", c do
    assert {:ok, _} = Session.input(c.session, "ricorda Conferma dal callback personalizzato.")
    pending = shown_pending(c, :knowledge)

    assert {:ok, _} =
             Session.input(c.session, "confermo",
               activity: :knowledge,
               pending: {pending.id, pending.revision}
             )

    assert_receive {:agent_event,
                    {:activity, %{type: {:mount, :knowledge}, key: :knowledge},
                     {:output, {:response, _, "Nota salvata" <> _, _}}}},
                   5000

    assert Enum.count(Events.history(c.id), &(&1.kind == :effect)) == 1
  end

  defp all_records(_session, %{next_cursor: nil, records: records}), do: records

  defp all_records(session, page) do
    assert {:ok, next} = Session.gam_page(session, page.next_cursor)
    page.records ++ all_records(session, next)
  end

  defp shown_pending(c, activity_mount) do
    assert_receive {:presentation, show}, 15_000
    assert is_binary(show["rendered_payload"])
    Session.presented(c.session, show["presentation_ref"])

    assert_receive {:agent_event,
                    {:activity, %{key: ^activity_mount}, {:output, {:pending, _, id}}}},
                   15_000

    {:ok, pid} = Server.activity_server(c.agent, activity_mount)
    Enum.find(Server.status(pid).pending, &(&1.id == id))
  end

  defp confirm(c, activity_mount, pending) do
    assert {:ok, _} =
             Session.decide(c.session, activity_mount, pending.presentation.ref, :confirm)
  end
end
