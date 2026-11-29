defmodule DemoSpectre.MissionDrafts do
  @moduledoc "Durable bindings between a mission's observed contact, saved draft and private files."

  import Ecto.Query

  alias DemoSpectre.{History, Payloads, Repo}

  @table "demo_mission_drafts"

  @doc "Records an observed contact for the session and Activity that read the page."
  @spec observe(String.t(), String.t(), String.t(), String.t()) :: :ok | {:error, term()}
  def observe(owner, activity, id, contact) do
    with {:ok, ref} <- Payloads.put(contact, %{}, store("observations")) do
      row = %{
        subject: owner,
        activity_ref: activity,
        observation_id: id,
        observation_payload_ref: ref
      }

      case write(fn -> Repo.insert_all(@table, [row], on_conflict: :nothing) end) do
        {1, _} ->
          :ok

        {0, _} ->
          discard("observations", ref)
          {:error, :observation_already_recorded}

        {:error, _} = error ->
          error
      end
    end
  end

  @doc "Reads the contact from exactly the supplied session, Activity and observation."
  @spec observation(String.t(), String.t(), String.t()) :: {:ok, String.t()} | {:error, term()}
  def observation(owner, activity, id) do
    query = from(row in record(owner, activity, id), select: row.observation_payload_ref)

    with {:ok, ref} <- lookup(query), do: Payloads.fetch(ref, %{}, store("observations"))
  end

  @doc "Saves the frozen draft for its observed contact and returns the private payload reference."
  @spec save(String.t(), String.t(), String.t(), map()) :: {:ok, String.t()} | {:error, term()}
  def save(owner, activity, id, %{"observation_id" => id, "to" => to} = args) do
    with {:ok, ^to} <- observation(owner, activity, id) do
      query = record(owner, activity, id)

      case load_draft(query) do
        {:error, :unknown_mission_reference} -> insert_draft(query, args)
        result -> exact_draft(result, args)
      end
    else
      {:ok, _other_contact} -> {:error, :recipient_mismatch}
      {:error, _} = error -> error
    end
  end

  def save(_, _, _, _), do: {:error, :invalid_draft_observation}

  @doc "Loads the saved draft for the exact session, Activity and observation."
  @spec fetch(String.t(), String.t(), String.t()) ::
          {:ok, %{arguments: map(), storage_ref: String.t()}} | {:error, term()}
  def fetch(owner, activity, id), do: load_draft(record(owner, activity, id))

  @doc "Reads the current binding before an Activity attempts to revise its delivery."
  @spec delivery_state(String.t(), String.t(), String.t()) ::
          {:ok, :unclaimed | :admitted | :moved} | {:error, term()}
  def delivery_state(owner, activity, id) do
    query =
      from(row in owned_record(owner, id),
        where: not is_nil(row.draft_payload_ref),
        select: {row.activity_ref, row.delivery_started}
      )

    case lookup(query) do
      {:ok, {^activity, false}} -> {:ok, :unclaimed}
      {:ok, {^activity, true}} -> {:ok, :admitted}
      {:ok, {_other_activity, _}} -> {:ok, :moved}
      {:error, _} = error -> error
    end
  end

  @doc "Rebinds an undelivered saved draft to a new Activity of the same session."
  @spec resume(String.t(), String.t(), String.t()) ::
          {:ok, %{arguments: map(), storage_ref: String.t()}} | {:error, term()}
  def resume(owner, id, new_activity) do
    owned = owned_record(owner, id)

    with {:ok, previous} <- lookup(select(owned, [row], row.activity_ref)),
         {:ok, draft} <- fetch(owner, previous, id),
         :ok <- rebind(owner, previous, id, new_activity) do
      {:ok, draft}
    end
  end

  defp rebind(owner, previous, id, new_activity) do
    # The PostgreSQL ledger head read inside delivery_status holds a share lock
    # until this transaction commits. Admission and reassignment stay ordered.
    result =
      write(fn ->
        Repo.transaction(fn ->
          case History.delivery_status("demo:" <> owner, previous, id) do
            {:ok, :editable} ->
              update_delivery(record(owner, previous, id), owned_record(owner, id),
                activity_ref: new_activity
              )

            {:ok, :admitted} ->
              {:error, :delivery_already_started}

            {:error, _} = error ->
              error
          end
        end)
      end)

    case result do
      {:ok, outcome} -> outcome
      {:error, _} = error -> error
    end
  end

  @doc "Claims the single delivery attempt after GAM admission, for the current Activity only."
  @spec claim_delivery(String.t(), String.t(), String.t()) :: :ok | {:error, term()}
  def claim_delivery(owner, activity, id) do
    owned = owned_record(owner, id)
    current = where(owned, [row], row.activity_ref == ^activity)
    update_delivery(current, owned, delivery_started: true)
  end

  defp update_delivery(query, owned, fields) do
    unclaimed =
      where(query, [row], not is_nil(row.draft_payload_ref) and not row.delivery_started)

    case write(fn -> Repo.update_all(unclaimed, set: fields) end) do
      {1, _} ->
        :ok

      {0, _} ->
        case lookup(select(owned, [row], row.delivery_started)) do
          {:ok, true} -> {:error, :delivery_already_started}
          {:ok, false} -> {:error, :unknown_mission_reference}
          {:error, _} = error -> error
        end

      {:error, _} = error ->
        error
    end
  end

  defp insert_draft(query, args) do
    with {:ok, bytes} <- Jason.encode(args),
         {:ok, ref} <- Payloads.put(bytes, %{}, store("drafts")) do
      unwritten = where(query, [row], is_nil(row.draft_payload_ref))
      fields = [draft_payload_ref: ref, draft_saved_at: NaiveDateTime.utc_now()]

      case write(fn -> Repo.update_all(unwritten, set: fields) end) do
        {1, _} ->
          {:ok, ref}

        {0, _} ->
          discard("drafts", ref)
          query |> load_draft() |> exact_draft(args)

        {:error, _} = error ->
          error
      end
    end
  end

  defp load_draft(query) do
    query =
      from(row in query,
        where: not is_nil(row.draft_payload_ref),
        select: row.draft_payload_ref
      )

    with {:ok, ref} <- lookup(query),
         {:ok, bytes} <- Payloads.fetch(ref, %{}, store("drafts")),
         {:ok, arguments} <- Jason.decode(bytes) do
      {:ok, %{arguments: arguments, storage_ref: ref}}
    end
  end

  defp exact_draft({:ok, %{arguments: args, storage_ref: ref}}, args), do: {:ok, ref}
  defp exact_draft({:ok, _different}, _args), do: {:error, :draft_changed}
  defp exact_draft({:error, _} = error, _args), do: error

  defp record(owner, activity, id),
    do: where(owned_record(owner, id), [row], row.activity_ref == ^activity)

  defp owned_record(owner, id),
    do: from(row in @table, where: row.subject == ^owner and row.observation_id == ^id)

  defp lookup(query) do
    case Repo.one(query) do
      nil -> {:error, :unknown_mission_reference}
      value -> {:ok, value}
    end
  rescue
    _error in [DBConnection.ConnectionError, Postgrex.Error] ->
      {:error, :mission_store_unavailable}
  end

  defp write(operation) do
    operation.()
  rescue
    _error in [DBConnection.ConnectionError, Postgrex.Error] ->
      # A lost commit reply can leave a valid binding. Keep its file for recovery.
      {:error, :mission_store_write_uncertain}
  end

  defp store(collection),
    do: [directory: Path.join(Application.fetch_env!(:demo_spectre, :data_root), collection)]

  defp discard(collection, reference),
    do: File.rm(Path.join(Keyword.fetch!(store(collection), :directory), reference))
end
