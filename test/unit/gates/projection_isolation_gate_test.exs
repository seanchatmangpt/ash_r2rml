# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.Gates.ProjectionIsolationGateTest do
  use ExUnit.Case, async: true

  @root Path.expand("../../..", __DIR__)

  # Path-boundary patterns: a preceding "/" or word char (e.g. a public IRI path segment such
  # as .../fibo/ontology/FND) is not a repo-path reference.
  @forbidden [
    ~r/(?<![\w\/.\-])ggen\//,
    ~r/(?<![\w\/.\-])ontology\//,
    ~r/ggen\.toml/,
    ~r/ggen\.lock/
  ]

  defp lib_files, do: Path.wildcard(Path.join(@root, "lib/**/*.{ex,exs}"))

  test "lib/ is non-empty (walk is not vacuous)" do
    assert length(lib_files()) > 5
  end

  test "no file under lib/ references the projection tree" do
    offenders =
      for file <- lib_files(),
          text = File.read!(file),
          re <- @forbidden,
          Regex.match?(re, text),
          do: {Path.relative_to(file, @root), inspect(re)}

    assert offenders == []
  end

  test "package files exclude projection inputs and bench" do
    files = AshR2RML.MixProject.package_files()
    assert "mix.exs" in files

    refute Enum.any?(files, &(&1 in ["ggen.toml", "ggen.lock"]))
    refute Enum.any?(files, &String.starts_with?(&1, "ontology/.staged"))
    refute Enum.any?(files, &String.starts_with?(&1, "ggen/"))
    refute Enum.any?(files, &String.starts_with?(&1, "bench/"))
    refute Enum.any?(files, &String.starts_with?(&1, "ontology/"))
  end

  test "the only projected file shipped to consumers is priv/graphlaw.pins" do
    assert File.regular?(Path.join(@root, "priv/graphlaw.pins"))

    assert Path.wildcard(Path.join(@root, "priv/**/*"))
           |> Enum.filter(&File.regular?/1)
           |> Enum.map(&Path.relative_to(&1, @root)) ==
             ["priv/graphlaw.pins"]
  end
end
