# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.Gates.ZeroEgressGateTest do
  use ExUnit.Case, async: true

  @root Path.expand("../../..", __DIR__)

  # The retired SPARQL stack is deleted, so this allowlist is empty. Any entry added back must
  # still be live (dep present / lib path present); `stale_entries/3` refuses dead entries.
  @pending_stage3_removal %{
    deps: [],
    lib_path_prefixes: []
  }

  @forbidden_deps [:tesla, :req, :finch, :mint, :hackney, :httpoison, :sparql_client]

  @forbidden_source [
    ~r/\bReq\./,
    ~r/\bFinch\b/,
    ~r/\bTesla\b/,
    ~r/:httpc\b/,
    ~r/:hackney\b/,
    ~r/\bMint\./,
    ~r/\bHTTPoison\b/,
    ~r/\bSPARQL\.Client\b/,
    ~r/:gen_tcp\.connect/,
    ~r/:ssl\.connect/
  ]

  defp lib_files, do: Path.wildcard(Path.join(@root, "lib/**/*.{ex,exs}"))

  defp pending_file?(file) do
    rel = Path.relative_to(file, @root)
    Enum.any?(@pending_stage3_removal.lib_path_prefixes, &String.starts_with?(rel, &1))
  end

  test "lib/ walk is non-empty" do
    assert length(lib_files()) > 5
  end

  test "lib/ source references no HTTP client or raw outbound socket" do
    offenders =
      for file <- lib_files(),
          not pending_file?(file),
          text = File.read!(file),
          re <- @forbidden_source,
          Regex.match?(re, text),
          do: {Path.relative_to(file, @root), inspect(re)}

    assert offenders == []
  end

  test "mix.exs deps contain no HTTP client outside the pending stage-3 allowlist" do
    names = for dep <- Mix.Project.config()[:deps], do: elem(dep, 0)
    allowed = @pending_stage3_removal.deps
    present = Enum.filter(@forbidden_deps, &(&1 in names))
    assert present -- allowed == []
  end

  # Returns {stale_deps, stale_paths}: allowlist entries with no live dep / no file under prefix.
  defp stale_entries(allowlist, dep_names, files) do
    stale_deps = Enum.reject(allowlist.deps, &(&1 in dep_names))

    stale_paths =
      Enum.reject(allowlist.lib_path_prefixes, fn prefix ->
        Enum.any?(files, &String.starts_with?(Path.relative_to(&1, @root), prefix))
      end)

    {stale_deps, stale_paths}
  end

  test "pending allowlist entries are still live (stale allowlist is refused)" do
    names = for dep <- Mix.Project.config()[:deps], do: elem(dep, 0)

    assert stale_entries(@pending_stage3_removal, names, lib_files()) == {[], []},
           "empty @pending_stage3_removal once the retired SPARQL stack is deleted"
  end

  test "negative control: a stale allowlist entry is detected" do
    names = for dep <- Mix.Project.config()[:deps], do: elem(dep, 0)

    tmp = Path.join(System.tmp_dir!(), "zero_egress_stale_#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(tmp, "lib/live"))
    File.write!(Path.join(tmp, "lib/live/a.ex"), "defmodule A do\nend\n")
    on_exit(fn -> File.rm_rf!(tmp) end)

    fixture_files = Path.wildcard(Path.join(tmp, "lib/**/*.ex"))
    assert fixture_files != []

    # Fixture files live outside @root; derive the live prefix through the same
    # Path.relative_to call the helper applies, so it matches whatever form that yields.
    live_prefix = Path.relative_to(Path.join(tmp, "lib/live"), @root)

    allowlist = %{
      deps: [:no_such_dep_for_stale_control],
      lib_path_prefixes: [live_prefix, "lib/retired_and_deleted_dir/"]
    }

    assert stale_entries(allowlist, names, fixture_files) ==
             {[:no_such_dep_for_stale_control], ["lib/retired_and_deleted_dir/"]}

    refute stale_entries(allowlist, names, fixture_files) == {[], []}
  end
end
