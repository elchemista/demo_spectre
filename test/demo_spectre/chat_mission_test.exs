defmodule DemoSpectre.ChatMissionTest do
  use ExUnit.Case, async: false
  alias DemoSpectre.Session

  test "chat composes, inspects, revises, answers and cancels independent missions" do
    session = start_supervised!({Session, self()})
    {:ok, _} = Session.input(session, "Nuova missione: confronta i preventivi")

    assert_receive {:agent_event,
                    {:activity, %{ref: ref, label: "confronta i preventivi"}, :started}},
                   5_000

    assert_receive {:agent_event, {:activity, %{ref: ^ref}, {:waiting_input, old_wait}}}, 5_000

    {:ok, _} = Session.input(session, "Come procede?")

    assert_receive {:agent_event, {:response, _, "Missione: confronta i preventivi" <> _, _}},
                   5_000

    {:ok, _} = Session.input(session, "Modifica la missione: includi i tempi di consegna")

    assert_receive {:agent_event, {:activity, %{ref: ^ref, revision: 1}, {:waiting_input, wait}}},
                   5_000

    assert wait.prompt =~ "tempi di consegna"
    {:ok, _} = Session.input(session, "Mostra il piano")

    assert_receive {:agent_event,
                    {:activity, %{ref: ^ref, revision: 1}, {:message, {:mission_status, status}}}},
                   5_000

    assert Enum.any?(status.steps, &(&1.title == "includi i tempi di consegna"))

    assert {:error, _} =
             Session.input(session, "vecchia risposta",
               activity: ref,
               pending: {old_wait.id, old_wait.revision}
             )

    assert {:ok, _} =
             Session.input(session, "tabella riassuntiva",
               activity: ref,
               pending: {wait.id, wait.revision}
             )

    assert_receive {:agent_event, {:activity, %{ref: ^ref}, {:completed, %{result: result}}}},
                   5_000

    assert result =~ "tabella riassuntiva"

    {:ok, _} = Session.input(session, "Nuova missione: prepara un inventario")

    assert_receive {:agent_event,
                    {:activity, %{ref: second, label: "prepara un inventario"}, :started}},
                   5_000

    {:ok, _} = Session.input(session, "Ferma la missione")
    assert_receive {:agent_event, {:activity, %{ref: ^second}, :cancelled}}, 5_000
  end

  test "an addressed edit changes only the chosen plan and preserves references in its text" do
    session = start_supervised!({Session, self()})

    [first, second] =
      for goal <- ["spedizioni", "fatture"] do
        {:ok, _} = Session.input(session, "Nuova missione: #{goal}")
        assert_receive {:agent_event, {:activity, %{ref: ref, label: ^goal}, :started}}, 5_000
        assert_receive {:agent_event, {:activity, %{ref: ^ref}, {:waiting_input, _}}}, 5_000
        ref
      end

    note = "verifica il documento #{first}"
    {:ok, _} = Session.input(session, "Modifica la missione #{String.upcase(second)}: #{note}")

    assert_receive {:agent_event, {:activity, %{ref: ^second, revision: 1}, {:waiting_input, _}}},
                   5_000

    {:ok, _} = Session.input(session, "Mostra il piano #{second}")

    assert_receive {:agent_event,
                    {:activity, %{ref: ^second}, {:message, {:mission_status, edited}}}},
                   5_000

    assert Enum.map(edited.steps, & &1.title) == ["fatture", note]

    {:ok, _} = Session.input(session, "Mostra il piano #{first}")

    assert_receive {:agent_event,
                    {:activity, %{ref: ^first, revision: 0}, {:message, {:mission_status, other}}}},
                   5_000

    assert Enum.map(other.steps, & &1.title) == ["spedizioni"]

    {:ok, _} =
      Session.input(session, "Modifica la missione: #{first} è il documento da verificare")

    assert_receive {:agent_event, {:response, _, "Ripeti il comando" <> _, _}}, 5_000
    {:ok, _} = Session.input(session, "Modifica la missione #{second}:")
    assert_receive {:agent_event, {:response, _, "Come vuoi modificare la missione?", _}}, 5_000
  end

  test "a real worker crash reaches the human and only an explicit retry relaunches the mission" do
    session = start_supervised!({Session, self()})
    %{agent: agent} = Session.info(session)
    {:ok, _} = Session.input(session, "Nuova missione: controlla il catalogo")

    assert_receive {:agent_event,
                    {:activity, %{ref: first, label: "controlla il catalogo"}, :started}},
                   5_000

    assert_receive {:agent_event, {:activity, %{ref: ^first}, {:waiting_input, _}}}, 5_000
    %{activity_connection: {owner, _}} = :sys.get_state(agent)

    [{pid, _}] =
      Registry.lookup(Spectre.Server.Registry, {Spectre.Server.Activities, owner, first})

    Process.exit(pid, :kill)
    assert_receive {:agent_event, {:activity, %{ref: ^first}, {:failed, :killed}}}, 5_000

    assert_receive {:agent_event,
                    {:response, _, "Missione «controlla il catalogo» interrotta" <> notice, _}},
                   5_000

    assert notice =~ "Rilancia #{first}"
    refute_receive {:agent_event, {:activity, %{retry_of: ^first}, :started}}, 100

    {:ok, _} = Session.input(session, "Rilancia #{first}")

    assert_receive {:agent_event,
                    {:activity, %{ref: second, retry_of: ^first, label: "controlla il catalogo"},
                     :started}},
                   5_000

    assert first != second
    assert_receive {:agent_event, {:activity, %{ref: ^second}, {:waiting_input, _}}}, 5_000
    {:ok, _} = Session.input(session, "Rilancia #{first}")
    assert_receive {:agent_event, {:response, _, "Nessuna missione" <> _, _}}, 5_000
    refute_receive {:agent_event, {:activity, %{retry_of: ^first}, :started}}, 100
  end
end
