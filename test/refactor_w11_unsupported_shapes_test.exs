# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.RefactorW11UnsupportedShapesTest do
  @moduledoc """
  VALUES, sub-SELECT and property paths are no longer pre-refused by OBDA; the GraphLaw
  engine owns them. Each shape must be answered correctly or refused with a typed refusal,
  never answered wrongly.
  """

  use ExUnit.Case, async: false

  alias AshR2RML.SPARQL.Local

  @s "https://schema.org/"

  @data """
  <urn:uuid:n1> <#{@s}name> "a" .
  <urn:uuid:n2> <#{@s}name> "b" .
  <urn:uuid:n1> <#{@s}age> "3"^^<http://www.w3.org/2001/XMLSchema#integer> .
  <urn:uuid:x1> <#{@s}a> <urn:uuid:x2> .
  <urn:uuid:x2> <#{@s}b> <urn:uuid:x3> .
  <urn:uuid:y1> <#{@s}b> <urn:uuid:y2> .
  """

  defp rows(sparql) do
    case Local.query(@data, sparql) do
      {:ok, obs} -> {:ok, obs.rows}
      {:error, %{code: code}} -> {:refused, code}
    end
  end

  defp answered_or_refused(sparql, expected_rows) do
    case rows(sparql) do
      {:ok, got} -> assert Enum.sort(got) == Enum.sort(expected_rows)
      {:refused, code} -> assert code == :REFUSED_UNSUPPORTED_SPARQL_FEATURE
    end
  end

  test "VALUES joins with the pattern" do
    answered_or_refused(
      ~s(SELECT ?n WHERE { VALUES ?n { "a" } ?s <#{@s}name> ?n }),
      [%{"n" => "a"}]
    )
  end

  test "sub-SELECT restricts the outer pattern" do
    answered_or_refused(
      "SELECT ?n WHERE { { SELECT ?s WHERE { ?s <#{@s}age> ?a } } ?s <#{@s}name> ?n }",
      [%{"n" => "a"}]
    )
  end

  test "property path sequence" do
    answered_or_refused(
      "SELECT ?o WHERE { ?s <#{@s}a>/<#{@s}b> ?o }",
      [%{"o" => "urn:uuid:x3"}]
    )
  end

  test "property path alternative" do
    answered_or_refused(
      "SELECT ?o WHERE { ?s <#{@s}a>|<#{@s}b> ?o }",
      [%{"o" => "urn:uuid:x2"}, %{"o" => "urn:uuid:x3"}, %{"o" => "urn:uuid:y2"}]
    )
  end

  test "property path inverse" do
    answered_or_refused(
      "SELECT ?o WHERE { <urn:uuid:x2> ^<#{@s}a> ?o }",
      [%{"o" => "urn:uuid:x1"}]
    )
  end

  test "plain BGP with a FILTER over a string literal containing a keyword is answered" do
    assert {:ok, [%{"n" => "a"}]} =
             rows(~s[SELECT ?n WHERE { ?s <#{@s}name> ?n FILTER(?n != "VALUES") } ORDER BY ?n LIMIT 1])
  end
end
