defmodule AshR2RML.WS5.SPARQLDependencyTest do
  use ExUnit.Case, async: true

  @root Path.expand("../..", __DIR__)

  test "the SPARQL libraries are absent from mix.exs deps and from the started applications" do
    mix_exs = File.read!(Path.join(@root, "mix.exs"))
    refute mix_exs =~ ~r/\{:sparql(_client)?\s*,/

    {:ok, applications} = :application.get_key(:ash_r2rml, :applications)
    refute :sparql in applications
    refute :sparql_client in applications
  end

  test "lib/ does not reference the SPARQL library modules" do
    offenders =
      @root
      |> Path.join("lib/**/*.ex")
      |> Path.wildcard()
      |> Enum.filter(fn path ->
        File.read!(path) =~ ~r/(?<![A-Za-z0-9_.])SPARQL\.(execute_query|Query\.Result|Algebra|Client)\b/
      end)

    assert offenders == []
  end

  test "SPARQL executes on the GraphLaw engine over real quads" do
    quads = [{{:iri, "https://schema.org/a"}, {:iri, "https://schema.org/name"}, {:literal, "Ada"}, nil}]

    assert {:ok, observation} =
             AshR2RML.SPARQL.Local.query(quads, "SELECT ?n WHERE { ?s <https://schema.org/name> ?n }")

    assert observation.strategy == :graphlaw
  end
end
