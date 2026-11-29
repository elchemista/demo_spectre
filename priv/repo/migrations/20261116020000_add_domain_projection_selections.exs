defmodule DemoSpectre.Repo.Migrations.AddDomainProjectionSelections do
  use Ecto.Migration

  def up do
    {:ok, statements} = Spectre.Ledger.DomainStore.upgrade_sql(table_prefix: "spectre_gam")
    Enum.each(statements, &execute/1)
  end

  # These derived columns are also part of fresh installations. Keep them
  # when rolling back only this compatibility migration.
  def down, do: :ok
end
