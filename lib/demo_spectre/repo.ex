defmodule DemoSpectre.Repo do
  use Ecto.Repo,
    otp_app: :demo_spectre,
    adapter: Ecto.Adapters.Postgres
end
