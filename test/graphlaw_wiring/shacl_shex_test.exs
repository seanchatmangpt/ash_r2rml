# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.GraphlawWiring.ShaclShexTest do
  use ExUnit.Case, async: true

  alias AshR2RML.Error
  alias AshR2RML.Graphlaw
  alias GraphlawEx.Result.Shacl, as: ShaclResult
  alias GraphlawEx.Result.Shex, as: ShexResult

  setup do
    if Graphlaw.available?(),
      do: :ok,
      else: {:skip, "GraphlawEx.Pool has no live member (graphlaw.wasm unavailable)"}
  end

  @shapes """
  @prefix sh: <http://www.w3.org/ns/shacl#> .
  @prefix ex: <https://schema.org/> .
  ex:PersonShape a sh:NodeShape ;
    sh:targetClass ex:Person ;
    sh:property [ sh:path ex:name ; sh:minCount 1 ] .
  """

  @good """
  @prefix ex: <https://schema.org/> .
  ex:alice a ex:Person ; ex:name "Alice" .
  """

  @bad """
  @prefix ex: <https://schema.org/> .
  ex:bob a ex:Person .
  """

  describe "shacl" do
    test "conforming data yields conforms: true" do
      assert {:ok, %ShaclResult{conforms: true}} = Graphlaw.shacl(data: @good, shapes: @shapes)
    end

    test "violating data yields conforms: false with at least one typed result" do
      assert {:ok, %ShaclResult{conforms: false, results: [_ | _]}} =
               Graphlaw.shacl(data: @bad, shapes: @shapes)
    end

    test "unparseable shapes are refused as a typed AshR2RML.Error" do
      assert {:error, %Error{}} = Graphlaw.shacl(data: @good, shapes: "this is not turtle {{{")
    end
  end

  describe "shex" do
    @schema """
    PREFIX ex: <https://schema.org/>
    ex:PersonS { ex:name . + }
    """

    test "conformant node yields conforms: true" do
      assert {:ok, %ShexResult{conforms: true, entries: [_ | _]}} =
               Graphlaw.shex(
                 data: @good,
                 schema: @schema,
                 map: "<https://schema.org/alice>@<https://schema.org/PersonS>"
               )
    end

    test "non-conformant node yields conforms: false" do
      assert {:ok, %ShexResult{conforms: false}} =
               Graphlaw.shex(
                 data: @bad,
                 schema: @schema,
                 map: "<https://schema.org/bob>@<https://schema.org/PersonS>"
               )
    end

    test "an invalid schema is refused as a typed AshR2RML.Error" do
      assert {:error, %Error{}} =
               Graphlaw.shex(data: @good, schema: "not shexc {{{", map: "<urn:uuid:s>@<urn:uuid:S>")
    end
  end
end
