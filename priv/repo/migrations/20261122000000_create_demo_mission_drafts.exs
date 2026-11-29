defmodule DemoSpectre.Repo.Migrations.CreateDemoMissionDrafts do
  use Ecto.Migration

  def change do
    create table(:demo_mission_drafts, primary_key: false) do
      add :subject, :text, primary_key: true
      add :observation_id, :string, size: 36, primary_key: true
      add :activity_ref, :string, size: 36, null: false
      add :observation_payload_ref, :string, size: 32, null: false
      add :draft_payload_ref, :string, size: 32
      add :draft_saved_at, :naive_datetime_usec
      add :delivery_started, :boolean, null: false, default: false
    end

    create index(:demo_mission_drafts, [:subject, :activity_ref])
  end
end
