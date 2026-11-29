defmodule DemoSpectreWeb.ChatLive do
  @moduledoc "Live showcase of one Agent, two Activity processes and their shared GAM Domain."
  use DemoSpectreWeb, :live_view
  alias DemoSpectre.{Events, Session}
  alias Spectre.Server
  @activity_mounts %{"outreach" => :outreach, "knowledge" => :knowledge}
  @consent_targets Map.put(@activity_mounts, "directive", :directive)
  @dev_mailbox Application.compile_env(:demo_spectre, :dev_routes, false)
  @tools ~w(lens kinetic mnemonic prism beam directive pulse ledger lab)

  @impl true
  def mount(_, _, socket) do
    socket =
      socket
      |> assign(
        page_title: "Spectre Playground",
        current_scope: nil,
        session: nil,
        agent: nil,
        session_id: nil,
        domain: "In attesa di connessione",
        target: "agent",
        mode: Application.get_env(:demo_spectre, :model_mode),
        spectre_version: Spectre.version(),
        ex_gam_version: Spectre.GAM.engine_version(),
        missions_enabled: DemoSpectre.OutreachMission.available?(),
        form: to_form(%{"text" => ""}, as: :chat),
        previews: %{},
        activity_mounts: %{},
        pending: [],
        activity_pending: %{},
        mission_questions: %{},
        dev_mailbox: @dev_mailbox,
        tool_hits: MapSet.new(),
        tools: @tools,
        revision: 0,
        act_count: 0,
        outcome_count: 0,
        tab: "activity",
        memory_form: to_form(%{"query" => "Elixir", "operation" => "search"}, as: :memory),
        memory_ids: MapSet.new(),
        last_route: nil,
        messages_count: 0,
        presentations: MapSet.new(),
        presentation_materials: [],
        last_revision: nil,
        gam_cursor: nil,
        gam_loaded: 0,
        operational: %{},
        diagnostics_error: nil,
        refresh_scheduled: false,
        error: nil
      )
      |> stream(:messages, [])
      |> stream(:activity, [])
      |> stream(:mailbox, [])
      |> stream(:memory_results, [])
      |> stream(:logs, [])
      |> stream(:records, [])

    if connected?(socket) do
      case Session.start(self()) do
        {:ok, session} ->
          Process.monitor(session)
          info = Session.info(session)
          Phoenix.PubSub.subscribe(DemoSpectre.PubSub, Events.topic(info.id))
          send(self(), :diagnostics_changed)

          {:ok,
           socket
           |> assign(
             session: session,
             agent: info.agent,
             session_id: info.id,
             domain: info.domain
           )
           |> message(
             "agent",
             welcome(socket.assigns.missions_enabled)
           )}

        {:error, _} ->
          {:ok,
           assign(
             socket,
             :error,
             "Avvio non riuscito. Controlla il log del server e la disponibilità di Lightpanda."
           )}
      end
    else
      {:ok, socket}
    end
  end

  @impl true
  def handle_event(_event, _params, %{assigns: %{session: nil}} = socket), do: {:noreply, socket}

  def handle_event("draft", %{"chat" => %{"text" => text}}, socket)
      when is_binary(text) and byte_size(text) <= 4000,
      do: {:noreply, assign(socket, :form, to_form(%{"text" => text}, as: :chat))}

  def handle_event("send", %{"chat" => %{"text" => text}}, socket) when is_binary(text) do
    text = String.trim(text)

    if text == "" or byte_size(text) > 4000 do
      {:noreply, put_flash(socket, :error, "Scrivi un messaggio di massimo 4.000 byte.")}
    else
      {:noreply,
       socket
       |> submit(text, socket.assigns.target)
       |> assign(:form, to_form(%{"text" => ""}, as: :chat))}
    end
  end

  def handle_event("target", %{"target" => target}, socket)
      when target in ["agent", "outreach", "knowledge"],
      do: {:noreply, assign(socket, :target, target)}

  def handle_event("quick", %{"command" => command}, socket) do
    commands = %{
      "visit" => {fixture_url("studio"), "agent"},
      "empty" => {fixture_url("no-email"), "agent"},
      "mission_draft" => {"missione bozza " <> fixture_url("studio"), "agent"},
      "mission_send" => {"missione invia " <> fixture_url("studio"), "agent"},
      "diagnostics" => {"diagnostica", "agent"},
      "memory" => {"memoria", "agent"},
      "hello" => {"hello", "agent"},
      "cache" => {"come procede il lavoro?", "agent"},
      "atlas" => {"mappa memoria", "agent"},
      "knowledge" => {"conoscenze", "agent"},
      "note" => {"ricorda Preferisco siti realizzati in Elixir.", "agent"},
      "notice" => {"notifica", "agent"},
      "status" => {"status", "agent"},
      "suspend" => {"stato ricerca", "outreach"},
      "resume" => {"riprendi ricerca", "outreach"}
    }

    case commands[command] do
      {text, target} -> {:noreply, submit(socket, text, target)}
      nil -> {:noreply, socket}
    end
  end

  def handle_event(
        "memory_query",
        %{"memory" => %{"query" => query, "operation" => operation}},
        socket
      )
      when is_binary(query) and byte_size(query) in 1..2000 and
             operation in ["search", "recall", "reflect"] do
    command = %{"search" => "cerca", "recall" => "memoria", "reflect" => "rifletti"}[operation]

    socket =
      assign(
        socket,
        :memory_form,
        to_form(%{"query" => query, "operation" => operation}, as: :memory)
      )

    {:noreply, submit(socket, command <> " " <> query, "knowledge")}
  end

  def handle_event("forget_memory", %{"id" => id}, socket) when is_binary(id) do
    if MapSet.member?(socket.assigns.memory_ids, id),
      do: {:noreply, submit(socket, "dimentica " <> id, "knowledge")},
      else:
        {:noreply,
         put_flash(socket, :error, "Ricordo non presente nei risultati di questa sessione.")}
  end

  def handle_event(
        "confirm",
        %{
          "activity_mount" => activity_mount,
          "id" => id,
          "revision" => revision,
          "presentation" => presentation,
          "answer" => answer
        },
        socket
      )
      when is_binary(activity_mount) and is_binary(id) and is_binary(revision) and
             is_binary(presentation) and byte_size(revision) <= 20 do
    with {:ok, mount} <- Map.fetch(@consent_targets, activity_mount),
         {number, ""} <- Integer.parse(revision),
         true <- answer in ["confermo", "annulla"],
         %{revision: ^number, status: :foreground, presentation: %{ref: ^presentation}} <-
           pending_for(socket, mount, id) do
      decision = if answer == "confermo", do: :confirm, else: :reject
      target = if mount == :directive, do: nil, else: mount

      case Session.decide(socket.assigns.session, target, presentation, decision) do
        {:ok, _} ->
          {:noreply,
           socket
           |> update(:activity_pending, &Map.delete(&1, presentation))
           |> message("user", "#{answer} · #{label(mount)}")}

        {:error, _} ->
          {:noreply,
           put_flash(
             socket,
             :error,
             "Questa richiesta è cambiata: attendi la nuova presentazione."
           )}
      end
    else
      _ -> {:noreply, put_flash(socket, :error, "Conferma scaduta o non più valida.")}
    end
  end

  def handle_event(
        "mission_answer",
        %{"activity" => ref, "wait_id" => id, "mission" => %{"text" => text}},
        socket
      )
      when is_binary(ref) and is_binary(id) and is_binary(text) and byte_size(text) <= 4000 do
    text = String.trim(text)

    with false <- text == "",
         %{id: ^id, revision: revision} <- socket.assigns.mission_questions[ref],
         {:ok, _} <-
           Session.input(socket.assigns.session, text, activity: ref, pending: {id, revision}) do
      {:noreply,
       socket
       |> update(:mission_questions, &Map.delete(&1, ref))
       |> message("user", text)}
    else
      _ -> {:noreply, put_flash(socket, :error, "La risposta non è stata accettata.")}
    end
  end

  def handle_event("presented", %{"ref" => ref}, socket) when is_binary(ref) do
    if MapSet.member?(socket.assigns.presentations, ref),
      do: Session.presented(socket.assigns.session, ref)

    {:noreply, assign(socket, :presentations, MapSet.delete(socket.assigns.presentations, ref))}
  end

  def handle_event("tab", %{"tab" => tab}, socket)
      when tab in ["activity", "gam", "mailbox", "memory", "logs"],
      do: {:noreply, assign(socket, :tab, tab)}

  def handle_event("refresh_activity_mount", _, socket) do
    with {:ok, activity_mount} <- Server.activity_server(socket.assigns.agent, :knowledge),
         do: send(activity_mount, :refresh)

    {:noreply, socket}
  end

  def handle_event("refresh_diagnostics", _, socket), do: {:noreply, schedule_refresh(socket)}

  def handle_event("more_records", _, %{assigns: %{gam_cursor: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("more_records", _, socket) do
    case Session.gam_page(socket.assigns.session, socket.assigns.gam_cursor) do
      {:ok, page} ->
        {:noreply,
         socket
         |> stream(:records, record_rows(page.records, socket.assigns.gam_loaded), limit: -200)
         |> assign(
           gam_cursor: page.next_cursor,
           gam_loaded: socket.assigns.gam_loaded + length(page.records)
         )}

      {:error, :stale_cursor} ->
        {:noreply, schedule_refresh(socket)}

      {:error, _} ->
        {:noreply, diagnostics_unavailable(socket)}
    end
  catch
    :exit, _ -> {:noreply, diagnostics_unavailable(socket)}
  end

  def handle_event(_, _, socket),
    do:
      {:noreply,
       put_flash(socket, :error, "Richiesta non valida. La sessione resta disponibile.")}

  @impl true
  def handle_info(:diagnostics_changed, socket), do: {:noreply, schedule_refresh(socket)}

  def handle_info(:refresh, %{assigns: %{session: nil}} = socket), do: {:noreply, socket}

  def handle_info(:refresh, socket) do
    socket = assign(socket, :refresh_scheduled, false)

    case Session.snapshot(socket.assigns.session) do
      {:error, _} -> {:noreply, diagnostics_unavailable(socket)}
      snapshot -> {:noreply, refresh_snapshot(socket, snapshot)}
    end
  catch
    :exit, _ -> {:noreply, diagnostics_unavailable(assign(socket, :refresh_scheduled, false))}
  end

  def handle_info(
        {:presentation, %{"presentation_ref" => ref, "rendered_payload" => body}},
        socket
      ) do
    item = %{id: "show-" <> ref, source: "gam", body: body, kind: :presentation, ref: ref}

    {:noreply,
     socket
     |> update(:presentations, &MapSet.put(&1, ref))
     |> update(:presentation_materials, fn materials ->
       [{ref, body} | List.keydelete(materials, ref, 0)] |> Enum.take(150)
     end)
     |> stream_insert(:messages, item, limit: -150)}
  end

  def handle_info(
        {:agent_event, {:activity, %{type: {:mount, activity_mount}}, {:output, event}}},
        socket
      ),
      do: {:noreply, agent_event(socket, activity_mount, event)}

  def handle_info({:agent_event, {:activity, %{type: {:mount, _}}, _}}, socket),
    do: {:noreply, socket}

  def handle_info({:agent_event, event}, socket),
    do: {:noreply, agent_event(socket, :agent, event)}

  def handle_info({:demo_event, event}, socket) do
    item = event_item(event)
    socket = stream_insert(socket, :activity, item, at: 0, limit: 150)

    socket =
      case event do
        %{kind: :routing, data: route} ->
          assign(socket, :last_route, route)

        %{kind: :memory_results, data: %{results: results}} ->
          rows =
            Enum.map(results, fn result ->
              %{id: result.id, text: Map.get(result.record, :text, ""), source: result.source}
            end)

          socket
          |> stream(:memory_results, rows, reset: true)
          |> assign(:memory_ids, MapSet.new(Enum.map(rows, & &1.id)))
          |> assign(:tab, "memory")

        %{kind: :effect, data: %{class: "demo.forget", payload: %{"payload" => %{selector: id}}}} ->
          socket
          |> stream_delete(:memory_results, %{id: id})
          |> assign(:memory_ids, MapSet.delete(socket.assigns.memory_ids, id))

        %{kind: :effect, data: %{class: "demo.log"}} ->
          socket |> stream_insert(:logs, item) |> assign(:tab, "logs")

        %{kind: :tool, data: %{tool: tool}} ->
          assign(socket, :tool_hits, MapSet.put(socket.assigns.tool_hits, to_string(tool)))

        %{kind: :effect, data: %{class: class}} when class in ["demo.email", "demo.beam"] ->
          stream_insert(socket, :mailbox, item, at: 0, limit: 100)

        %{kind: :draft} ->
          stream_insert(socket, :mailbox, item, at: 0, limit: 100)

        _ ->
          socket
      end

    {:noreply, socket}
  end

  def handle_info({:DOWN, _, :process, session, _}, %{assigns: %{session: session}} = socket),
    do: {:noreply, disconnected(socket)}

  def handle_info(_, socket), do: {:noreply, socket}

  @spec disconnected(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  defp disconnected(socket) do
    assign(socket,
      error: "Sessione terminata. Ricarica la pagina per iniziare una nuova sessione.",
      session: nil,
      agent: nil,
      pending: [],
      activity_pending: %{},
      mission_questions: %{},
      previews: %{},
      presentations: MapSet.new(),
      presentation_materials: []
    )
  end

  @spec refresh_snapshot(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  defp refresh_snapshot(socket, snapshot) do
    pending =
      Enum.flat_map(snapshot.activity_mounts, fn {activity_mount, state} ->
        Enum.map(state.pending, &Map.put(&1, :activity_mount, activity_mount))
      end)

    gam = snapshot.gam

    socket =
      assign(socket,
        activity_mounts: snapshot.activity_mounts,
        pending: pending,
        revision: gam.revision,
        act_count: Map.get(gam.counts, :acts, 0),
        outcome_count: Map.get(gam.counts, :outcomes, 0),
        operational: snapshot.root,
        diagnostics_error: nil
      )

    socket =
      if gam.revision != socket.assigns.last_revision do
        socket
        |> stream(:records, record_rows(gam.records), reset: true)
        |> assign(
          last_revision: gam.revision,
          gam_cursor: gam.next_cursor,
          gam_loaded: length(gam.records)
        )
      else
        socket
      end

    socket
  end

  @spec diagnostics_unavailable(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  defp diagnostics_unavailable(socket) do
    assign(
      socket,
      :diagnostics_error,
      "Diagnostica temporaneamente non disponibile. Gli ultimi dati restano visibili; la chat è attiva."
    )
  end

  @spec schedule_refresh(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  defp schedule_refresh(%{assigns: %{session: nil}} = socket), do: socket
  defp schedule_refresh(%{assigns: %{refresh_scheduled: true}} = socket), do: socket

  defp schedule_refresh(socket) do
    Process.send_after(self(), :refresh, 50)
    assign(socket, :refresh_scheduled, true)
  end

  @spec record_rows([map()], non_neg_integer()) :: [map()]
  defp record_rows(records, offset \\ 0) do
    records
    |> Enum.with_index(offset)
    |> Enum.map(fn {record, ordinal} ->
      %{
        id: "gam-#{record.kind}-" <> record_ref(record, ordinal),
        kind: record.kind,
        text: inspect(record, pretty: true, limit: 30, printable_limit: 4000)
      }
    end)
  end

  @spec record_ref(map(), non_neg_integer()) :: String.t()
  defp record_ref(%{ref: ref}, _ordinal) when is_binary(ref) and byte_size(ref) > 0, do: ref

  defp record_ref(record, ordinal) do
    digest = :crypto.hash(:sha256, :erlang.term_to_binary(record)) |> Base.encode16(case: :lower)
    "#{ordinal}-#{digest}"
  end

  @spec submit(Phoenix.LiveView.Socket.t(), String.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  defp submit(%{assigns: %{agent: nil}} = socket, _, _), do: socket

  defp submit(socket, text, target) do
    opts =
      case @activity_mounts[target] do
        nil -> []
        mount -> [activity: mount]
      end

    case Session.input(socket.assigns.session, text, opts) do
      {:ok, _} -> message(socket, "user", text)
      {:error, reason} -> put_flash(socket, :error, "Input non accettato: #{inspect(reason)}")
    end
  end

  @spec agent_event(Phoenix.LiveView.Socket.t(), atom(), tuple()) :: Phoenix.LiveView.Socket.t()
  defp agent_event(socket, activity_mount, {:response, _, text, _}),
    do: message(socket, to_string(activity_mount), text)

  defp agent_event(socket, activity_mount, {:preview, interaction, generation, chunk}) do
    id = "preview-#{activity_mount}-#{interaction}-#{generation}"
    body = Map.get(socket.assigns.previews, id, "") <> chunk

    socket
    |> assign(:previews, Map.put(socket.assigns.previews, id, body))
    |> stream_insert(
      :messages,
      %{
        id: id,
        source: to_string(activity_mount),
        body: body,
        kind: :preview,
        ref: nil,
        preview_status: :streaming
      },
      limit: -150
    )
  end

  defp agent_event(socket, activity_mount, {:preview_end, interaction, generation, status}) do
    id = "preview-#{activity_mount}-#{interaction}-#{generation}"
    {body, previews} = Map.pop(socket.assigns.previews, id)
    socket = assign(socket, :previews, previews)

    if is_binary(body) do
      stream_insert(
        socket,
        :messages,
        %{
          id: id,
          source: to_string(activity_mount),
          body: body,
          kind: :preview,
          ref: nil,
          preview_status: if(status == :completed, do: :completed, else: :interrupted)
        },
        limit: -150
      )
    else
      socket
    end
  end

  defp agent_event(socket, activity_mount, {:callback_error, _, callback, _}),
    do:
      message(
        socket,
        "system",
        "Errore #{label(activity_mount)} / #{callback}. Consulta il log locale."
      )

  defp agent_event(socket, :agent, {:activity, activity, event}),
    do: mission_event(socket, activity, event)

  defp agent_event(socket, _, _), do: socket

  defp mission_event(socket, %{ref: activity, revision: revision}, {:pending, ref}) do
    case List.keyfind(socket.assigns.presentation_materials, ref, 0) do
      {^ref, body} ->
        pending = %{
          id: ref,
          revision: revision,
          activity_mount: :directive,
          activity_ref: activity,
          status: :foreground,
          presentation: %{ref: ref, rendered_payload: body}
        }

        socket
        |> clear_mission_inputs(activity)
        |> update(:activity_pending, &Map.put(&1, ref, pending))

      nil ->
        socket
    end
  end

  defp mission_event(socket, %{ref: ref}, {:waiting_input, %{prompt: prompt} = wait})
       when is_binary(prompt) do
    socket
    |> clear_mission_inputs(ref)
    |> update(:mission_questions, &Map.put(&1, ref, wait))
  end

  defp mission_event(socket, %{ref: ref}, {:signalled, _, {:ok, %{revision: revision}}}) do
    update(socket, :activity_pending, fn pending ->
      Map.reject(pending, fn {_, item} ->
        item.activity_ref == ref and item.revision < revision
      end)
    end)
  end

  defp mission_event(socket, %{ref: ref}, {:completed, _}), do: clear_mission_inputs(socket, ref)
  defp mission_event(socket, %{ref: ref}, {:failed, _}), do: clear_mission_inputs(socket, ref)
  defp mission_event(socket, %{ref: ref}, :cancelled), do: clear_mission_inputs(socket, ref)
  defp mission_event(socket, _activity, _event), do: socket

  defp clear_mission_inputs(socket, activity) do
    socket
    |> update(
      :activity_pending,
      &Map.reject(&1, fn {_, pending} -> pending.activity_ref == activity end)
    )
    |> update(:mission_questions, &Map.delete(&1, activity))
  end

  defp pending_for(socket, :directive, id), do: socket.assigns.activity_pending[id]

  defp pending_for(socket, activity_mount, id),
    do: Enum.find(socket.assigns.pending, &(&1.activity_mount == activity_mount and &1.id == id))

  defp event_item(
         %{kind: :draft, data: %{reference: ref, to: to, subject: subject, body: body}} = event
       ),
       do: %{
         id: event.id,
         time: event.time,
         kind: :draft,
         text: "Riferimento bozza: #{ref}\nA: #{to}\nOggetto: #{subject}\n\n#{body}"
       }

  defp event_item(event),
    do: Map.put(event, :text, inspect(event.data, pretty: true, limit: 15, printable_limit: 1800))

  defp welcome(true),
    do:
      "Ciao! Puoi scrivermi normalmente. Se vuoi cercare un contatto su un sito e preparare un’email, dimmi cosa ti serve. Puoi continuare a scrivere mentre Directive lavora."

  defp welcome(false),
    do:
      "Benvenuto. Apri il sito di esempio per preparare un’email. Puoi continuare a usare Memoria o avviare la diagnostica."

  @spec preview_label(atom()) :: String.t()
  defp preview_label(:streaming), do: "anteprima · proposta in preparazione"
  defp preview_label(:completed), do: "bozza completata · nessuna azione eseguita da questo testo"
  defp preview_label(:interrupted), do: "anteprima interrotta · testo incompleto"

  @spec message(Phoenix.LiveView.Socket.t(), String.t(), String.t()) ::
          Phoenix.LiveView.Socket.t()
  defp message(socket, source, body) do
    id = "message-#{System.unique_integer([:positive, :monotonic])}"

    stream_insert(socket, :messages, %{id: id, source: source, body: body, kind: :text, ref: nil},
      limit: -150
    )
  end

  @spec fixture_url(String.t()) :: String.t()
  defp fixture_url(page),
    do: "http://127.0.0.1:#{DemoSpectreWeb.Endpoint.config(:http)[:port]}/fixtures/#{page}"

  @spec busy?(map(), String.t()) :: boolean()
  defp busy?(activity_mounts, target),
    do: get_in(activity_mounts, [@activity_mounts[target], :busy]) == true

  @spec label(atom() | String.t()) :: String.t()
  defp label(value),
    do:
      Map.get(
        %{
          "agent" => "Agente",
          "outreach" => "Ricerca",
          "knowledge" => "Memoria",
          "directive" => "Directive",
          "user" => "Tu",
          "gam" => "GAM · richiesta di consenso",
          "system" => "Sistema"
        },
        to_string(value),
        to_string(value)
      )
end
