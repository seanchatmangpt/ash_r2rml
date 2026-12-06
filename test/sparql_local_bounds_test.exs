# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.SPARQLLocalBoundsTest do
  use ExUnit.Case, async: true

  alias AshR2RML.SPARQL.{Local, Query}

  @nquads """
  <urn:uuid:1> <https://schema.org/name> "a" .
  <urn:uuid:2> <https://schema.org/name> "b" .
  <urn:uuid:3> <https://schema.org/name> "c" .
  """

  @select "SELECT ?s WHERE { ?s ?p ?o }"

  test "invalid max_rows is refused before the engine runs (fails before fix: engine error surfaced)" do
    # The query text is rejected by the engine; only an up-front bound check can win.
    assert {:error, %{code: :REFUSED_RESOURCE_BOUND}} =
             Local.query(@nquads, "SELECT garbage {", max_rows: 0)

    assert {:error, %{code: :REFUSED_RESOURCE_BOUND}} =
             Local.query(@nquads, "SELECT garbage {", max_rows: :many)
  end

  test "raw engine row count is bounded before decoding (fails before fix: no :raw_rows evidence)" do
    assert {:error, %{code: :REFUSED_RESOURCE_BOUND} = refusal} =
             Local.query(@nquads, @select, max_rows: 1)

    assert inspect(refusal) =~ "raw_rows"
  end

  test "within bound still succeeds" do
    assert {:ok, %{rows: rows}} = Local.query(@nquads, @select, max_rows: 3)
    assert length(rows) == 3
  end

  test "oversized N-Quads text is refused (fails before fix: no input bound)" do
    assert {:error, %{code: :REFUSED_RESOURCE_BOUND}} =
             Local.query(@nquads, @select, max_nquads_bytes: 10)
  end

  test "Query.load_file bounds by file size (fails before fix: opts ignored)" do
    path = Path.join(System.tmp_dir!(), "w5_#{System.unique_integer([:positive])}.rq")
    File.write!(path, @select)
    on_exit(fn -> File.rm(path) end)

    assert {:error, %{code: :REFUSED_RESOURCE_BOUND}} = Query.load_file(path, max_bytes: 5)
    assert {:ok, %Query{form: :select}} = Query.load_file(path)
    assert {:error, %{code: :REFUSED_READ_FAILED}} = Query.load_file(path <> ".missing")
  end
end
