defmodule DemoSpectre.Repo.Migrations.CreateSpectreStorage do
  use Ecto.Migration

  def up do
    {:ok, coordination} = Spectre.Ledger.ServerStore.Postgres.migration_sql()

    {:ok, %{up: history}} =
      Spectre.GAM.Ledger.Store.Postgres.migration_sql(table_prefix: "spectre_gam")

    Enum.each(coordination ++ history, &execute/1)
  end

  def down do
    {:ok, %{down: history}} =
      Spectre.GAM.Ledger.Store.Postgres.migration_sql(table_prefix: "spectre_gam")

    Enum.each(history, &execute/1)
    drop table(:spectre_server_store)
    execute("DROP SEQUENCE public.spectre_server_store_revision")
  end
end
