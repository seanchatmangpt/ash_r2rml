# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.GraphlawWiring.SparqlLawTest do
  use ExUnit.Case, async: true

  alias AshR2RML.Error
  alias AshR2RML.Graphlaw
  alias GraphlawEx.Result.Sparql, as: SparqlResult

  setup do
    if Graphlaw.available?(),
      do: :ok,
      else: {:skip, "GraphlawEx.Pool has no live member (graphlaw.wasm unavailable)"}
  end

  @data "<urn:uuid:s> <urn:uuid:p> <urn:uuid:o> .\n<urn:uuid:s2> <urn:uuid:p> <urn:uuid:o2> .\n"
  @nquads "<urn:uuid:s> <urn:uuid:p> <urn:uuid:o> .\n"

  describe "sparql through the wired facade" do
    test "ASK returns a typed boolean result" do
      assert {:ok, %SparqlResult{kind: :boolean, value: true}} =
               Graphlaw.sparql(data: @data, query: "ASK { <urn:uuid:s> <urn:uuid:p> ?o }")

      assert {:ok, %SparqlResult{kind: :boolean, value: false}} =
               Graphlaw.sparql(data: @data, query: "ASK { <urn:uuid:none> <urn:uuid:p> ?o }")
    end

    test "SELECT returns typed variables and one row per solution" do
      assert {:ok, %SparqlResult{kind: :solutions, variables: vars, rows: rows}} =
               Graphlaw.sparql(data: @data, query: "SELECT ?s WHERE { ?s <urn:uuid:p> ?o }")

      assert vars == ["s"]
      assert length(rows) == 2
    end

    test "CONSTRUCT returns a graph result with its quad count" do
      assert {:ok, %SparqlResult{kind: :graph, quads: 2, nquads: nq}} =
               Graphlaw.sparql(
                 data: @data,
                 query: "CONSTRUCT { ?s <urn:uuid:q> ?o } WHERE { ?s <urn:uuid:p> ?o }"
               )

      assert nq =~ "urn:uuid:q"
    end

    test "a malformed query is refused as a typed AshR2RML.Error" do
      assert {:error, %Error{}} = Graphlaw.sparql(data: @data, query: "SELEKT nonsense")
    end

    test "sparql! raises the typed error on refusal" do
      assert_raise Error, fn -> Graphlaw.sparql!(data: @data, query: "SELEKT nonsense") end
    end
  end

  describe "law through the wired facade" do
    test "a law chain without a lease is never admitted (default lease policy :required)" do
      steps = [%{"step" => "record-receipts"}]

      assert {:error, %Error{code: code}} =
               AshR2RML.Law.run(@nquads, steps, dialect: "nquads")

      assert code in [:REFUSED_UNAUTHORIZED, :REFUSED_LEASE_REQUIRED, :REFUSED_INVALID_OPTION]
    end

    test "Graphlaw.law/2 without a lease is refused with a typed error" do
      assert {:error, %Error{code: code}} =
               Graphlaw.law(
                 data: %{"text" => @nquads, "dialect" => "nquads"},
                 steps: [%{"step" => "record-receipts"}]
               )

      assert code in [:REFUSED_UNAUTHORIZED, :REFUSED_LEASE_REQUIRED, :REFUSED_INVALID_OPTION]
    end

    test "R_proj minted by canonical is stable and a valid blake3 id" do
      assert {:ok, id} = AshR2RML.Law.project(@nquads, dialect: "nquads")
      assert {:ok, ^id} = AshR2RML.Law.r_proj(id)
      assert {:ok, ^id} = AshR2RML.Law.project(@nquads, dialect: "nquads")
    end
  end
end
