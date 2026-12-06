defmodule AshR2RML.WS5.RDFDependencyTest do
  use ExUnit.Case, async: true

  @root Path.expand("../..", __DIR__)

  test "the :rdf dependency is absent from mix.exs deps and the started application set" do
    mix_exs = File.read!(Path.join(@root, "mix.exs"))
    refute mix_exs =~ ~r/\{:rdf\s*,/

    {:ok, applications} = :application.get_key(:ash_r2rml, :applications)
    refute :rdf in applications
  end

  test "lib/ makes no RDF.* module calls" do
    offenders =
      Path.join(@root, "lib/**/*.ex")
      |> Path.wildcard()
      |> Enum.filter(fn path ->
        File.read!(path) =~ ~r/(?<![\w.])RDF\.(Graph|Literal|IRI|Turtle|NTriples|Description|iri|literal)\b/
      end)

    assert offenders == []
  end
end
