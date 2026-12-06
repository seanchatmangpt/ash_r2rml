# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.SparqlTextCapTest do
  use ExUnit.Case, async: false

  alias AshR2RML.OBDA
  alias AshR2RML.SPARQL.GraphlawResult

  doctest AshR2RML.OBDA, only: [check_sparql_size: 2]

  @query "SELECT * WHERE { ?s ?p ?o }"

  setup do
    previous = Application.fetch_env(:ash_r2rml, :max_sparql_bytes)

    on_exit(fn ->
      case previous do
        {:ok, v} -> Application.put_env(:ash_r2rml, :max_sparql_bytes, v)
        :error -> Application.delete_env(:ash_r2rml, :max_sparql_bytes)
      end
    end)

    :ok
  end

  test "over-cap text is refused before any scan" do
    size = byte_size(@query)
    Application.put_env(:ash_r2rml, :max_sparql_bytes, size - 1)

    assert OBDA.check_sparql_size(@query) == {:error, {:refused_resource_bound, :sparql_text, size, size - 1}}
    assert {:error, %AshR2RML.Error{code: :REFUSED_RESOURCE_BOUND}} = OBDA.query([], @query)
    assert OBDA.constant_subject(@query) == nil
    refute OBDA.order_by?(@query <> " ORDER BY ?s")
  end

  test "at-cap text is accepted" do
    Application.put_env(:ash_r2rml, :max_sparql_bytes, byte_size(@query))

    assert OBDA.check_sparql_size(@query) == :ok

    # Past the size gate, the empty source is refused for a different reason.
    assert {:error, %AshR2RML.Error{code: code}} = OBDA.query([], @query)
    refute code == :REFUSED_RESOURCE_BOUND
  end

  test "unknown keyword is refused, not atomized" do
    assert GraphlawResult.keyword_atom("DROP") == {:error, {:unknown_query_keyword, "DROP"}}
    assert GraphlawResult.form_of("DROP ALL") == nil
  end

  test "control: known keywords map through the literal table" do
    assert GraphlawResult.keyword_atom("select") == {:ok, :select}
    assert GraphlawResult.keyword_atom("DESCRIBE") == {:ok, :describe}
    assert GraphlawResult.form_of("ASK {}") == :ask
    assert OBDA.check_sparql_size(@query) == :ok
  end
end
