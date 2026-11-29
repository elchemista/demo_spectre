defmodule DemoSpectre.Repo.Migrations.CreateDomainProjection do
  use Ecto.Migration

  def up do
    {:ok, %{up: statements}} =
      Spectre.Ledger.DomainStore.migration_sql(table_prefix: "spectre_gam")

    Enum.each(statements, &execute/1)
  end

  def down do
    {:ok, %{down: statements}} =
      Spectre.Ledger.DomainStore.migration_sql(table_prefix: "spectre_gam")

    Enum.each(statements, &execute/1)
  end
end
