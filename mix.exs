defmodule DemoSpectre.MixProject do
  use Mix.Project

  def project do
    [
      app: :demo_spectre,
      version: "0.1.0",
      elixir: "~> 1.19",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      lockfile: if(local_spectre?(), do: "mix.local.lock", else: "mix.lock"),
      aliases: aliases(),
      deps: deps(),
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      listeners: [Phoenix.CodeReloader]
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {DemoSpectre.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  def cli do
    [
      preferred_envs: [precommit: :test]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    spectre_deps() ++
      [
        # Enables reproducible VETTORE_BUILD=1 source builds on clean machines.
        {:rustler, "~> 0.38.0", runtime: false},
        {:req, "~> 0.5"},
        {:swoosh, "~> 1.30"},
        {:ecto_sql, "~> 3.14"},
        {:postgrex, "~> 0.22.4"},
        {:phoenix, "~> 1.8.16"},
        {:phoenix_html, "~> 4.1"},
        {:phoenix_live_reload, "~> 1.2", only: :dev},
        {:phoenix_live_view, "~> 1.2.0"},
        {:lazy_html, ">= 0.1.0", only: :test},
        {:esbuild, "~> 0.10", runtime: Mix.env() == :dev},
        {:tailwind, "~> 0.5", runtime: Mix.env() == :dev},
        {:heroicons,
         github: "tailwindlabs/heroicons",
         tag: "v2.2.0",
         sparse: "optimized",
         app: false,
         compile: false,
         depth: 1},
        {:daisyui,
         github: "saadeghi/daisyui",
         tag: "v5.5.20",
         sparse: "packages/bundle",
         app: false,
         compile: false,
         depth: 1},
        {:telemetry_metrics, "~> 1.0"},
        {:telemetry_poller, "~> 1.0"},
        {:jason, "~> 1.2"},
        {:dns_cluster, "~> 0.2.0"},
        {:bandit, "~> 1.5"}
      ]
  end

  # Production uses the immutable revisions. A complete development workspace uses sibling paths.
  defp spectre_deps do
    {pins, _} = Code.eval_file("spectre.lock.exs", __DIR__)

    Enum.map(pins, fn {name, %{git: git, ref: ref}} ->
      if local_spectre?() do
        {name, path: Path.expand("../#{name}", __DIR__), override: true}
      else
        unless Regex.match?(~r/\A[0-9a-f]{40}\z/, ref),
          do: raise("Spectre dependencies require full commit SHAs")

        {name, git: git, ref: ref, override: true}
      end
    end)
  end

  defp local_spectre? do
    case System.get_env("SPECTRE_LOCAL_DEPS") do
      nil ->
        {pins, _} = Code.eval_file("spectre.lock.exs", __DIR__)

        Mix.env() in [:dev, :test] and
          Enum.all?(pins, fn {name, _pin} ->
            File.regular?(Path.expand("../#{name}/mix.exs", __DIR__))
          end)

      value ->
        value == "1"
    end
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "ecto.setup", "assets.setup", "assets.build"],
      "ecto.setup": ["ecto.create", "ecto.migrate"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"],
      "assets.setup": ["tailwind.install --if-missing", "esbuild.install --if-missing"],
      "assets.build": ["compile", "tailwind demo_spectre", "esbuild demo_spectre"],
      "assets.deploy": [
        "tailwind demo_spectre --minify",
        "esbuild demo_spectre --minify",
        "phx.digest"
      ],
      precommit: [
        "cmd elixir scripts/check_spectre_pins.exs",
        "compile --warnings-as-errors",
        "format",
        "test"
      ]
    ]
  end
end
