# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.MixProject do
  @moduledoc false
  use Mix.Project

  @version "26.11.25"
  @name "AshR2RML"
  @description "W3C R2RML and RDF semantic mapping compiler for Ash Framework"
  @github_url "https://github.com/seanchatmangpt/ash_r2rml"

  def project do
    [
      app: :ash_r2rml,
      version: @version,
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      package: package(),
      deps: deps(),
      elixirc_paths: elixirc_paths(Mix.env()),
      elixirc_options: elixirc_options(),
      docs: &docs/0,
      dialyzer: [plt_add_apps: [:jason, :mix, :graphlaw_ex], ignore_warnings: ".dialyzer_ignore.exs"],
      test_coverage: [
        tool: ExCoveralls,
        summary: [
          threshold: 70
        ]
      ],
      consolidate_protocols: Mix.env() == :prod,
      aliases: aliases(),
      name: @name,
      source_url: @github_url,
      homepage_url: "https://github.com/seanchatmangpt/ash_r2rml",
      description: @description
    ]
  end

  def cli do
    [
      preferred_envs: [
        coveralls: :test,
        "coveralls.github": :test
      ]
    ]
  end

  defp fmam_popcorn?, do: System.get_env("FMAM_POPCORN") == "1"

  defp elixirc_paths(env) do
    cond do
      fmam_popcorn?() ->
        lib =
          "lib/**/*.ex"
          |> Path.wildcard()
          |> Enum.reject(&popcorn_excluded?/1)

        # :test keeps test/support under every profile so the suite and its support modules
        # compile under both FMAM_POPCORN settings.
        if env == :test, do: lib ++ ["test/support"], else: lib

      env == :test ->
        ["lib", "test/support"]

      true ->
        ["lib"]
    end
  end

  defp popcorn_excluded?(path) do
    String.starts_with?(path, "lib/mix/") or
      path in [
        "lib/ash_r2rml.ex",
        "lib/ash_r2rml/application.ex",
        "lib/ash_r2rml/action/query.ex",
        "lib/ash_r2rml/delta.ex",
        "lib/ash_r2rml/error.ex",
        "lib/ash_r2rml/formatter.ex",
        "lib/ash_r2rml/graphlaw.ex",
        "lib/ash_r2rml/law.ex",
        "lib/ash_r2rml/obda.ex",
        "lib/ash_r2rml/obda/worker.ex",
        "lib/ash_r2rml/obda_in_memory.ex",
        "lib/ash_r2rml/query_builder.ex",
        "lib/ash_r2rml/renderers.ex",
        "lib/ash_r2rml/security.ex",
        "lib/ash_r2rml/sparql/graphlaw_result.ex",
        "lib/ash_r2rml/sparql/local.ex"
      ]
  end

  # The Popcorn build rejects the host modules above, but compiled pure files keep pointing at
  # them (compiler.ex -> Security, nquads.ex -> Graphlaw and OBDA, sparql.ex -> GraphlawResult)
  # and at GraphlawEx modules that are not in the popcorn dep set (materialization_bound.ex,
  # introspection/manifest.ex). Those references are suppressed here (not edited in files this
  # profile does not own); at runtime they die loudly with :undef. Host builds are unchanged.
  # Mirrors ash_graphlaw's elixirc_options/0.
  defp elixirc_options do
    if fmam_popcorn?() do
      [
        no_warn_undefined: [
          AshR2RML.OBDA,
          AshR2RML.SPARQL.GraphlawResult,
          AshR2RML.Security,
          AshR2RML.Graphlaw,
          GraphlawEx.Capability.Limits,
          GraphlawEx.Capability.Registry,
          GraphlawEx.Introspection
        ]
      ]
    else
      []
    end
  end

  def docs do
    [
      homepage_url: @github_url,
      source_url: @github_url,
      source_ref: "v#{@version}",
      main: "readme",
      extras: [
        {"README.md", title: "Home"},
        {"LICENSES/MIT.txt", title: "License"},
        "CHANGELOG.md",
        {"documentation/reference/dsl_cheatsheet.md", title: "DSL Cheatsheet"}
      ],
      groups_for_extras: [
        Reference: [
          "documentation/reference/dsl_cheatsheet.md"
        ],
        "About AshR2RML": [
          "CHANGELOG.md"
        ]
      ],
      groups_for_modules: [
        "Core API": [
          AshR2RML,
          AshR2RML.Resource,
          AshR2RML.Resource.Info,
          AshR2RML.Compiler,
          AshR2RML.CompilationReceipt,
          AshR2RML.Refusal,
          AshR2RML.Subject,
          AshR2RML.Type,
          AshR2RML.R2RML
        ],
        "Mapping IR": [
          AshR2RML.Mapping,
          ~r/^AshR2RML\.Mapping\./
        ],
        OBDA: [
          AshR2RML.Graphlaw,
          ~r/^AshR2RML\.OBDA\./,
          ~r/^AshR2RML\.SPARQL\./,
          AshR2RML.Security
        ],
        Internals: ~r/.*/
      ]
    ]
  end

  defp package do
    [
      maintainers: [
        "AshR2RML contributors"
      ],
      licenses: ["MIT"],
      files: package_files(),
      links: %{
        "GitHub" => @github_url,
        "Changelog" => "#{@github_url}/blob/main/CHANGELOG.md",
        "Documentation" => "https://hexdocs.pm/ash_r2rml"
      }
    ]
  end

  # File-only list: no directories, the public install/render mix tasks ship, the dev-only
  # generate_docs task does not, no ontop/jdbc/docker.
  def package_files do
    lib =
      "lib/**/*.ex"
      |> Path.wildcard()
      |> Enum.reject(&(&1 == "lib/mix/tasks/ash_r2rml.generate_docs.ex"))

    docs =
      ["usage-rules/**/*.md", "README*", "LICENSE*", "LICENSES/*.txt", "CHANGELOG*"]
      |> Enum.flat_map(&Path.wildcard/1)

    (lib ++ docs ++ [".formatter.exs", "mix.exs", "AGENTS.md", "usage-rules.md", "priv/graphlaw.pins"])
    |> Enum.filter(&File.regular?/1)
    |> Enum.reject(&String.match?(&1, ~r/j[d]bc|on[t]op|dock[e]r/i))
    |> Enum.reject(&String.match?(&1, ~r/^bench\//))
    |> Enum.uniq()
    |> Enum.sort()
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    if fmam_popcorn?() do
      [extra_applications: [:logger, :crypto]]
    else
      [
        extra_applications: [:logger, :crypto],
        mod: {AshR2RML.Application, []}
      ]
    end
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    if fmam_popcorn?() do
      [
        {:ash, "~> 3.0 and >= 3.38.0"},
        {:db_connection, "~> 2.0 and >= 2.10.3"},
        {:spark, "~> 2.7"},
        {:jason, "~> 1.4"},
        {:telemetry, "~> 1.0"}
      ]
    else
      [
        {:ash, "~> 3.0 and >= 3.38.0"},
        {:db_connection, "~> 2.0 and >= 2.10.3"},
        graphlaw_ex_dep(),
      {:ash_postgres, "~> 2.0", only: [:test]},
      {:ash_json_api, "~> 1.7", only: [:test]},
      {:simple_sat, "~> 0.1", only: [:dev, :test]},
      {:ash_sqlite, "~> 0.2", only: [:test]},
      {:ash_csv, "~> 0.9.8", only: [:test]},
      {:ash_cubdb, "~> 0.6.2", only: [:test]},
      {:ash_cloak, "~> 0.4", only: [:test]},
      {:cloak, "~> 1.1", only: [:test]},
      {:spark, "~> 2.7"},
      {:jason, "~> 1.4"},
      {:telemetry, "~> 1.0"},
      {:igniter, ">= 0.6.29 and < 1.0.0-0", [env: :prod, hex: "igniter", repo: "hexpm", optional: true]},
      {:benchee, "~> 1.3", only: [:dev, :test]},
      {:ex_doc, "~> 0.37", only: [:dev, :test], runtime: false},
      {:git_ops, "~> 2.7", only: [:dev], runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:sobelow, "~> 0.15", only: [:dev, :test], runtime: false},
      {:excoveralls, "~> 0.18.0", only: [:dev, :test]},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false}
    ]
    end
  end

  # Publish order: graphlaw_ex -> ash_r2rml -> ash_a2a. Until graphlaw_ex is on Hex the dep is a
  # sibling path dep (override with ASH_R2RML_GRAPHLAW_EX_PATH; CI checks graphlaw out into
  # _graphlaw/ and sets that variable). Set ASH_R2RML_HEX_DEPS=1 once graphlaw_ex is on Hex.
  # SWAP_TO_HEX_ON_RELEASE
  defp graphlaw_ex_dep do
    if System.get_env("ASH_R2RML_HEX_DEPS") == "1" do
      {:graphlaw_ex, "~> 26.11.25"}
    else
      {:graphlaw_ex, path: System.get_env("ASH_R2RML_GRAPHLAW_EX_PATH") || "../graphlaw/graphlaw_ex"}
    end
  end

  defp aliases do
    [
      sobelow: "sobelow --skip",
      credo: "credo --strict",
      "spark.formatter": "spark.formatter --extensions AshR2RML.Resource",
      "spark.cheat_sheets": "spark.cheat_sheets --extensions AshR2RML.Resource",
      # Bare names resolve to the two aliases above, which carry --extensions.
      "ash_r2rml.codegen": ["spark.formatter", "spark.cheat_sheets"]
    ]
  end
end
