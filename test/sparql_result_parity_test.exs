# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.SPARQLResultParityTest do
  use ExUnit.Case, async: true

  alias AshR2RML.{Parity, Refusal}
  alias AshR2RML.SPARQL.{GraphlawResult, Local, Result}

  @p "https://schema.org/name"
  @q "http://purl.org/dc/terms/title"
  @a "urn:uuid:00000000-0000-0000-0000-00000000000a"
  @b "urn:uuid:00000000-0000-0000-0000-00000000000b"

  defp graph do
    [
      {{:iri, @a}, {:iri, @p}, {:literal, "one"}, nil},
      {{:iri, @b}, {:iri, @p}, {:literal, "two"}, nil}
    ]
  end

  describe "Result.bound/3" do
    test "passes through at or under the bound, refuses over it, ignores non-ok" do
      ok = {:ok, :bindings, [%{"a" => 1}, %{"a" => 2}]}
      assert Result.bound(ok, :s, 2) == ok

      assert {:error, %Refusal{code: :REFUSED_RESOURCE_BOUND}} = Result.bound(ok, :s, 1)
      assert Result.bound({:error, :x}, :s, 1) == {:error, :x}
    end
  end

  describe "GraphlawResult.form_of/1" do
    test "skips comments and the PREFIX/BASE prologue" do
      assert GraphlawResult.form_of("PREFIX a: <urn:uuid:1> # c\nSELECT * WHERE {}") == :select
      assert GraphlawResult.form_of("# lead\nASK { ?s ?p ?o }") == :ask
      assert GraphlawResult.form_of("CONSTRUCT { ?s ?p ?o } WHERE { ?s ?p ?o }") == :construct
      assert GraphlawResult.form_of("INSERT DATA { }") == nil
    end
  end

  describe "Result.hash_rows/1" do
    test "order-insensitive, sensitive to content and multiplicity" do
      r1 = %{"a" => 1}
      r2 = %{"a" => 2}

      assert Result.hash_rows([r1, r2]) == Result.hash_rows([r2, r1])
      assert Result.hash_rows([r1, r2]) != Result.hash_rows([r1, %{"a" => 3}])
      assert Result.hash_rows([r1, r1]) != Result.hash_rows([r1])
      assert Result.hash_rows([]) == Result.hash_rows([])
      assert Result.hash_rows([]) != Result.hash_rows([r1])
    end
  end

  describe "Parity.compare/5" do
    test "mismatch yields unverified receipt with differing hashes and counts" do
      receipt = Parity.compare(:sparql_sql, "s", [%{"a" => 1}], [%{"a" => 2}])

      refute receipt.verified?
      refute receipt.observed?
      assert receipt.left_result_sha256 != receipt.right_result_sha256
      assert {receipt.left_count, receipt.right_count} == {1, 1}
    end

    test "empty inputs verify with equal hashes" do
      receipt = Parity.compare(:sparql_sql, "s", [], [])
      assert receipt.verified?
      assert receipt.left_result_sha256 == receipt.right_result_sha256
      assert {receipt.left_count, receipt.right_count} == {0, 0}
    end

    test "duplicate rows are a multiset, not a set" do
      row = %{"a" => 1}
      receipt = Parity.compare(:sparql_sql, "s", [row, row], [row])
      refute receipt.verified?
      assert {receipt.left_count, receipt.right_count} == {2, 1}

      assert Parity.compare(:sparql_sql, "s", [row, row], [row, row]).verified?
    end
  end

  describe "Local.query/3" do
    test "SELECT returns native-valued rows on the graphlaw strategy" do
      assert {:ok, obs} = Local.query(graph(), "SELECT ?s ?o WHERE { ?s <#{@p}> ?o }")
      assert obs.strategy == :graphlaw
      assert obs.result_kind == :bindings
      assert obs.query_form == :select

      assert Enum.sort_by(obs.rows, & &1["s"]) == [
               %{"s" => @a, "o" => "one"},
               %{"s" => @b, "o" => "two"}
             ]

      assert obs.result_sha256 == Result.hash_rows(Enum.reverse(obs.rows))
    end

    test "ASK true and false" do
      assert {:ok, yes} = Local.query(graph(), "ASK { ?s <#{@p}> \"one\" }")
      assert yes.result_kind == :boolean
      assert yes.rows == [%{"ask" => true}]
      assert yes.query_form == :ask

      assert {:ok, no} = Local.query(graph(), "ASK { ?s <#{@p}> \"absent\" }")
      assert no.rows == [%{"ask" => false}]
      assert no.result_sha256 != yes.result_sha256
    end

    test "CONSTRUCT returns rdf rows" do
      q = "CONSTRUCT { ?s <#{@q}> ?o } WHERE { ?s <#{@p}> ?o }"
      assert {:ok, obs} = Local.query(graph(), q)
      assert obs.result_kind == :rdf
      assert obs.query_form == :construct

      assert Enum.sort_by(obs.rows, & &1["subject"]) == [
               %{"subject" => @a, "predicate" => @q, "object" => "one"},
               %{"subject" => @b, "predicate" => @q, "object" => "two"}
             ]

      assert obs.result_sha256 == Result.hash_rows(Enum.reverse(obs.rows))
    end

    test "max_rows bounds the result with a typed refusal" do
      assert {:error, %Refusal{code: :REFUSED_RESOURCE_BOUND}} =
               Local.query(graph(), "SELECT ?s WHERE { ?s <#{@p}> ?o }", max_rows: 1)
    end
  end
end
