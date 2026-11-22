defmodule DemoSpectre.History do
  @moduledoc """
  Host-side PostgreSQL history queries, also usable after a Session has stopped.

  These are trusted administrative reads, not agent tools or browser routes.
  Batch listings return metadata only, with an exclusive revision cursor.
  `verify/1` uses the existing GAM Reader to verify canonical batch contents.
  The LiveView's GAM inspector remains a redacted live Domain projection.
  """
  import Ecto.Query
  alias DemoSpectre.Repo
  alias Spectre.GAM.Ledger.Store

  @doc "Returns the application's existing canonical GAM ledger adapter."
  def store,
    do: {Store.Postgres, repo: Repo, table_prefix: "spectre_gam", query_opts: [log: false]}

  @doc "Reads one persisted Domain head; it does not start or query an AgentServer."
  def head(domain), do: Store.head(store(), domain)

  @doc "The persisted Domain read model, sharing the canonical ledger's Repo."
  def domain_store, do: {Spectre.Ledger.DomainStore, repo: Repo, table_prefix: "spectre_gam"}

  @doc "Reads a current persisted Domain record without starting an AgentServer."
  def record(domain, collection, ref) do
    load_schemas()
    alias Spectre.GAM.Domain.Projection.{Rows, Store}

    with {:ok, %{handle: handle, cursor: cursor}} <- Store.head(domain_store(), domain),
         {:ok, rows} <- Store.fetch(domain_store(), handle, cursor, [{collection, ref}]) do
      case Map.fetch(rows, {collection, ref}) do
        {:ok, bytes} -> Rows.decode(bytes)
        :error -> :not_found
      end
    end
  end

  @doc "Reads a bounded page of Domain records; a changed revision invalidates the cursor."
  def records(domain, collection, opts \\ []) do
    load_schemas()
    alias Spectre.GAM.Domain.Projection.{Rows, Store}

    with {:ok, %{handle: handle, cursor: cursor}} <- Store.head(domain_store(), domain),
         {:ok, rows, next} <- Store.page(domain_store(), handle, cursor, collection, opts) do
      Enum.reduce_while(rows, {:ok, []}, fn {key, bytes}, {:ok, found} ->
        case Rows.decode(bytes) do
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

  @doc """
  Verifies a captured history from genesis, returning its entry count.

  Audit reads load the trusted installed Spectre packages and demo modules
  before decoding canonical symbols in a fresh VM. No atom or module is created
  from database content. Unknown symbols still fail closed. Ledger input remains
  bounded by one atomic batch; this does not instantiate a Domain projection.
  """
  def verify(domain) do
    load_schemas()

    Spectre.GAM.Ledger.Reader.reduce(
      store(),
      domain,
      %{revision: 0, head_digest: Spectre.GAM.Ledger.Entry.genesis_digest()},
      0,
      fn entries, count -> {:ok, count + length(entries)} end
    )
  end

  defp load_schemas do
    Application.load(:demo_spectre)

    schemas =
      [:demo_spectre | Application.spec(:demo_spectre, :applications)]
      |> Enum.filter(fn app ->
        app in [:demo_spectre, :spectre] or String.starts_with?(Atom.to_string(app), "spectre_")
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
