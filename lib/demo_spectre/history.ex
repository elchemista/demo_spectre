defmodule DemoSpectre.History do
  @moduledoc """
  Host-side PostgreSQL history queries, also usable after a Session has stopped.

  These are trusted administrative reads, not agent tools or browser routes.
  Batch listings return metadata only, with an exclusive revision cursor.
  `verify/1` uses the existing GAM Reader to verify canonical batch contents.
  The LiveView's GAM inspector remains a redacted live Domain projection.
  """
  import Ecto.Query
  alias Spectre.GAM.History, as: GAMHistory
  alias DemoSpectre.Repo
  alias Spectre.GAM.Projection

  @doc "Returns the application's existing canonical GAM ledger adapter."
  def store,
    do: GAMHistory.postgres(repo: Repo, table_prefix: "spectre_gam", query_opts: [log: false])

  @doc "Reads one persisted Domain head; it does not start or query an AgentServer."
  def head(domain), do: GAMHistory.head(store(), domain)

  @doc "The persisted Domain read model, sharing the canonical ledger's Repo."
  def domain_store, do: {Spectre.Ledger.DomainStore, repo: Repo, table_prefix: "spectre_gam"}

  @doc "Reads a current persisted Domain record without starting an AgentServer."
  def record(domain, collection, ref) do
    load_schemas()

    with {:ok, %{handle: handle, cursor: cursor}} <- Projection.head(domain_store(), domain),
         {:ok, rows} <- Projection.fetch(domain_store(), handle, cursor, [{collection, ref}]) do
      case Map.fetch(rows, {collection, ref}) do
        {:ok, bytes} -> Projection.decode(bytes)
        :error -> :not_found
      end
    end
  end

  @doc "Reads a bounded page of Domain records; a changed revision invalidates the cursor."
  def records(domain, collection, opts \\ []) do
    load_schemas()

    with {:ok, %{handle: handle, cursor: cursor}} <-
           Projection.head(domain_store(), domain),
         do: records_at(handle, cursor, collection, opts)
  end

  defp records_at(handle, cursor, collection, opts) do
    with {:ok, rows, next} <-
           Projection.page(domain_store(), handle, cursor, collection, opts) do
      Enum.reduce_while(rows, {:ok, []}, fn {key, bytes}, {:ok, found} ->
        case Projection.decode(bytes) do
          {:ok, record} -> {:cont, {:ok, [{key, record} | found]}}
          {:error, _} = error -> {:halt, error}
        end
      end)
      |> case do
        {:ok, records} -> {:ok, Enum.reverse(records), next}
        error -> error
      end
    end
  end

  @doc "Checks for an admitted delivery after the coordinator has fenced the old revision."
  @spec delivery_status(String.t(), String.t(), String.t()) ::
          {:ok, :admitted | :editable} | {:error, term()}
  def delivery_status(domain, activity, draft) do
    with {:ok, %{revision: revision, head_digest: digest}} <- head(domain),
         {:ok, %{handle: handle, cursor: %{revision: ^revision, head_digest: ^digest} = cursor}} <-
           Projection.head(domain_store(), domain) do
      delivery_page(domain, activity, draft, handle, cursor, [])
    else
      _ -> {:error, :delivery_history_unavailable}
    end
  end

  defp delivery_page(domain, activity, draft, handle, cursor, opts) do
    with {:ok, acts, next} <- records_at(handle, cursor, :acts, opts) do
      status =
        Enum.reduce_while(acts, {:ok, :editable}, fn {_, act}, acc ->
          case delivery_matches(act, domain, activity, draft) do
            {:ok, true} -> {:halt, {:ok, :admitted}}
            {:ok, false} -> {:cont, acc}
            {:error, _} = error -> {:halt, error}
          end
        end)

      case status do
        {:ok, :editable} when not is_nil(next) ->
          delivery_page(domain, activity, draft, handle, cursor, after: next)

        result ->
          result
      end
    end
  end

  defp delivery_matches(%{class: "demo.mission_email", consequence: consequence}, domain, ref, id) do
    with {:ok, material} <- delivery_material(consequence, domain) do
      {:ok,
       match?(
         %{
           "execution_context" => %{"activity" => %{"ref" => ^ref}},
           "payload" => %{"observation_id" => ^id}
         },
         material
       )}
    end
  end

  defp delivery_matches(_act, _domain, _activity, _draft), do: {:ok, false}

  defp delivery_material(%{"payload" => %{"spectre_payload" => 1, "reference" => ref}}, domain) do
    config = Application.get_env(:demo_spectre, :payload_store)
    context = %{domain_ref: domain, kind: :operation}

    with {:ok, bytes} <- Spectre.Payload.Store.fetch(config, ref, context),
         do: Spectre.Server.Checkpoint.decode_snapshot(bytes)
  end

  defp delivery_material(material, _domain), do: {:ok, material}

  @doc """
  Verifies a captured history from genesis, returning its entry count.

  Audit reads load the trusted ExGAM, Spectre and demo modules
  before decoding canonical symbols in a fresh VM. No atom or module is created
  from database content. Unknown symbols still fail closed. Ledger input remains
  bounded by one atomic batch; this does not instantiate a Domain projection.
  """
  def verify(domain) do
    load_schemas()

    GAMHistory.verify(store(), domain)
  end

  defp load_schemas do
    :ok = GAMHistory.load_schemas()
    Application.load(:demo_spectre)

    schemas =
      [:demo_spectre | Application.spec(:demo_spectre, :applications)]
      |> Enum.filter(fn app ->
        app in [:demo_spectre, :spectre] or
          String.starts_with?(Atom.to_string(app), "spectre_")
      end)
      |> Enum.flat_map(fn app ->
        Application.load(app)
        Application.spec(app, :modules)
      end)

    :ok = Code.ensure_all_loaded(schemas)
  end

  @doc "Lists up to 100 batch metadata rows for exactly one Domain, after a revision."
  def batches(domain, after_revision \\ 0, limit \\ 20)

  def batches(domain, after_revision, limit)
      when is_binary(domain) and byte_size(domain) > 0 and is_integer(after_revision) and
             after_revision >= 0 and is_integer(limit) and limit in 1..100 do
    Repo.all(
      from(batch in "spectre_gam_batches",
        where: batch.domain_ref == ^domain and batch.first_revision > ^after_revision,
        order_by: [asc: batch.first_revision],
        limit: ^limit,
        select:
          map(batch, [
            :domain_ref,
            :batch_id,
            :first_revision,
            :last_revision,
            :entry_count,
            :head_digest
          ])
      )
    )
  end

  def batches(_, _, _), do: raise(ArgumentError, "invalid history domain, revision or limit")
end
