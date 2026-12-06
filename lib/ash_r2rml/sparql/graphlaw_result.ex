# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.SPARQL.GraphlawResult do
  @moduledoc """
  Maps decoded `GraphlawEx.Result.Sparql` results onto `AshR2RML.SPARQL.Observation`.

  Row shapes follow the `AshR2RML.SPARQL.Result` row contract: SELECT rows are
  `%{"var" => native}` maps (unbound cells omitted), ASK is `[%{"ask" => bool}]`,
  graph results are `%{"subject","predicate","object"}` rows (plus `"graph"` for
  named-graph quads). Terms map IRI -> string, `xsd:boolean`/`xsd:integer` -> native,
  `xsd:double`/`xsd:float` -> float, `xsd:decimal` -> lexical string, anything else
  (plain, language-tagged, other datatypes) -> lexical string. Blank nodes map to `"_:id"`.

  Language tags and non-numeric datatypes are not carried into rows: such literals collapse
  to their lexical string, so they also do not influence `result_sha256` (`"hi"@en` and
  `"hi"` hash identically).

  `result_sha256` is `AshR2RML.SPARQL.Result.hash_rows/1` over the rows. The observation's
  `strategy` is `:graphlaw`.

  ## Examples

      iex> AshR2RML.SPARQL.GraphlawResult.form_of("PREFIX a: <urn:uuid:1> # c\\nSELECT * WHERE {}")
      :select
  """

  alias AshR2RML.SPARQL.{Observation, Result}
  alias GraphlawEx.Result.{Sparql, Term}

  @xsd "http://www.w3.org/2001/XMLSchema#"

  @type form :: :select | :ask | :construct | :describe | nil
  @type nq_term ::
          {:iri, String.t()} | {:bnode, String.t()} | {:literal, String.t(), String.t() | nil, String.t() | nil}

  @doc "Lexical query form after stripping comments and the PREFIX/BASE prologue; `nil` if none found."
  @spec form_of(String.t()) :: form()
  def form_of(query) when is_binary(query) do
    query |> strip_prologue() |> keyword()
  end

  @doc """
  Builds an `Observation` from a decoded `%GraphlawEx.Result.Sparql{}` and the query text.
  """
  @spec to_observation(Sparql.t(), String.t()) :: {:ok, Observation.t()} | {:error, term()}
  def to_observation(%Sparql{kind: :solutions, variables: vars, rows: rows}, query)
      when is_list(vars) and is_list(rows) do
    build(:bindings, Enum.map(rows, &solution_row(vars, &1)), query)
  end

  def to_observation(%Sparql{kind: :boolean, value: value}, query) when is_boolean(value) do
    build(:boolean, [%{"ask" => value}], query)
  end

  def to_observation(%Sparql{kind: :graph, nquads: nq}, query) when is_binary(nq) do
    with {:ok, quads} <- parse_nquads(nq) do
      build(:rdf, Enum.map(quads, &graph_row/1), query)
    end
  end

  def to_observation(other, _query), do: {:error, {:unsupported_result, other}}

  @doc """
  Reads N-Quads text into `%{"s", "p", "o"}` rows (plus `"g"` when a graph label is present).
  Terms are `{:iri, s}`, `{:bnode, id}` or `{:literal, lexical, datatype | nil, lang | nil}`.
  """
  @spec parse_nquads(String.t()) :: {:ok, [map()]} | {:error, {:nquads_syntax, pos_integer(), String.t()}}
  def parse_nquads(text) when is_binary(text) do
    text
    |> String.split(["\r\n", "\n"])
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {line, n}, {:ok, acc} ->
      case parse_line(String.trim(line)) do
        :skip -> {:cont, {:ok, acc}}
        {:ok, row} -> {:cont, {:ok, [row | acc]}}
        :error -> {:halt, {:error, {:nquads_syntax, n, line}}}
      end
    end)
    |> case do
      {:ok, rows} -> {:ok, Enum.reverse(rows)}
      error -> error
    end
  end

  # -- observation -----------------------------------------------------------

  defp build(kind, rows, query) do
    {:ok,
     %Observation{
       strategy: :graphlaw,
       query_sha256: :crypto.hash(:sha256, query) |> Base.encode16(case: :lower),
       query_form: form_of(query),
       status: :PARTIAL_ALIVE,
       standing: :observed_graphlaw_execution,
       evidence_kind: :wasm_execution,
       result_kind: kind,
       result_sha256: Result.hash_rows(rows),
       rows: rows,
       metadata: %{engine: :graphlaw}
     }}
  end

  defp solution_row(vars, cells) do
    vars
    |> Enum.zip(cells)
    |> Enum.reject(fn {_v, cell} -> is_nil(cell) end)
    |> Map.new(fn {v, cell} -> {String.trim_leading(v, "?"), wire_native(cell)} end)
  end

  defp graph_row(row) do
    base = %{
      "subject" => nq_native(row["s"]),
      "predicate" => nq_native(row["p"]),
      "object" => nq_native(row["o"])
    }

    case row do
      %{"g" => g} -> Map.put(base, "graph", nq_native(g))
      _ -> base
    end
  end

  defp wire_native(%Term{type: type, value: v, datatype: dt}) when type in ["uri", "iri"], do: iri_or(v, dt)
  defp wire_native(%Term{type: "bnode", value: v}), do: "_:" <> to_string(v)
  defp wire_native(%Term{type: "literal", value: v, datatype: dt}), do: native(v, dt)
  defp wire_native(%Term{value: v}), do: v
  defp wire_native(other), do: other

  defp iri_or(v, _dt), do: v

  defp nq_native({:iri, v}), do: v
  defp nq_native({:bnode, v}), do: "_:" <> v
  defp nq_native({:literal, lex, dt, _lang}), do: native(lex, dt)

  defp native(lex, @xsd <> "boolean") when lex in ["true", "1"], do: true
  defp native(lex, @xsd <> "boolean") when lex in ["false", "0"], do: false

  defp native(lex, @xsd <> "integer") do
    case Integer.parse(lex) do
      {i, ""} -> i
      _ -> lex
    end
  end

  defp native(lex, @xsd <> dt) when dt in ["double", "float"] do
    case Float.parse(lex) do
      {f, ""} -> f
      _ -> lex
    end
  end

  defp native(lex, _dt), do: lex

  # -- query form ------------------------------------------------------------

  defp strip_prologue(q) do
    q |> String.trim_leading() |> strip_step()
  end

  defp strip_step("#" <> rest) do
    case String.split(rest, "\n", parts: 2) do
      [_, tail] -> strip_prologue(tail)
      [_] -> ""
    end
  end

  defp strip_step(s) do
    case Regex.run(~r/\A(?:PREFIX(?=\s)|BASE(?=[\s<]))/i, s) do
      [kw] ->
        rest = binary_part(s, byte_size(kw), byte_size(s) - byte_size(kw))
        if String.upcase(kw) == "PREFIX", do: drop_prefix_decl(rest), else: drop_iri(rest)

      nil ->
        s
    end
  end

  # PREFIX name: <iri>
  defp drop_prefix_decl(rest), do: rest |> String.split(">", parts: 2) |> after_iri()
  defp drop_iri(rest), do: rest |> String.split(">", parts: 2) |> after_iri()

  defp after_iri([_, tail]), do: strip_prologue(tail)
  defp after_iri(_), do: ""

  @keywords %{
    "select" => :select,
    "ask" => :ask,
    "construct" => :construct,
    "describe" => :describe
  }

  @doc """
  Maps a query keyword (any case) to its form atom through a literal table; never mints atoms.

      iex> AshR2RML.SPARQL.GraphlawResult.keyword_atom("Select")
      {:ok, :select}
      iex> AshR2RML.SPARQL.GraphlawResult.keyword_atom("DROP")
      {:error, {:unknown_query_keyword, "DROP"}}
  """
  @spec keyword_atom(String.t()) ::
          {:ok, :select | :ask | :construct | :describe} | {:error, {:unknown_query_keyword, String.t()}}
  def keyword_atom(kw) when is_binary(kw) do
    case Map.fetch(@keywords, String.downcase(kw)) do
      {:ok, form} -> {:ok, form}
      :error -> {:error, {:unknown_query_keyword, kw}}
    end
  end

  defp keyword(s) do
    with [_, kw] <- Regex.run(~r/\A(SELECT|ASK|CONSTRUCT|DESCRIBE)\b/i, s),
         {:ok, form} <- keyword_atom(kw) do
      form
    else
      _ -> nil
    end
  end

  # -- n-quads ---------------------------------------------------------------

  defp parse_line(""), do: :skip
  defp parse_line("#" <> _), do: :skip

  defp parse_line(line) do
    with {:ok, s, r1} <- subject(line),
         {:ok, {:iri, _} = p, r2} <- iri_term(skip_ws(r1)),
         {:ok, o, r3} <- object(skip_ws(r2)),
         {:ok, g, r4} <- graph_label(skip_ws(r3)),
         "." <> tail <- skip_ws(r4),
         true <- tail == "" or String.starts_with?(skip_ws(tail), "#") do
      row = %{"s" => s, "p" => p, "o" => o}
      {:ok, if(g, do: Map.put(row, "g", g), else: row)}
    else
      _ -> :error
    end
  end

  defp skip_ws(s), do: String.trim_leading(s)

  defp subject(s) do
    case iri_term(s) do
      {:ok, _, _} = ok -> ok
      :error -> bnode_term(s)
    end
  end

  defp object("\"" <> rest), do: literal(rest, [])

  defp object(s) do
    case iri_term(s) do
      {:ok, _, _} = ok -> ok
      :error -> bnode_term(s)
    end
  end

  defp graph_label("." <> _ = s), do: {:ok, nil, s}

  defp graph_label(s) do
    case subject(s) do
      {:ok, g, rest} -> {:ok, g, rest}
      :error -> :error
    end
  end

  defp iri_term("<" <> rest) do
    case String.split(rest, ">", parts: 2) do
      [iri, tail] ->
        case unescape_iri(iri) do
          {:ok, s} -> {:ok, {:iri, s}, tail}
          :error -> :error
        end

      _ ->
        :error
    end
  end

  defp iri_term(_), do: :error

  # Surrogates and code points above U+10FFFF are syntax errors, never raises.
  defp unescape_iri(iri) do
    bad =
      Regex.scan(~r/\\u([0-9A-Fa-f]{4})|\\U([0-9A-Fa-f]{8})/, iri)
      |> Enum.any?(fn [_ | groups] ->
        hex = groups |> Enum.find("", &(&1 != ""))
        not valid_cp?(String.to_integer(hex, 16))
      end)

    if bad do
      :error
    else
      {:ok,
       Regex.replace(~r/\\u([0-9A-Fa-f]{4})|\\U([0-9A-Fa-f]{8})/, iri, fn _, a, b ->
         <<String.to_integer(if(a == "", do: b, else: a), 16)::utf8>>
       end)}
    end
  end

  defp valid_cp?(cp), do: cp in 0..0xD7FF or cp in 0xE000..0x10FFFF

  defp bnode_term("_:" <> rest) do
    case Regex.run(~r/\A([A-Za-z0-9_][A-Za-z0-9_.\-]*?)(?=\s|\.\s*\z|\.\s*#|\z)/, rest) do
      [_, id] -> {:ok, {:bnode, id}, String.replace_prefix(rest, id, "")}
      _ -> :error
    end
  end

  defp bnode_term(_), do: :error

  # Literal body scanner (after the opening quote).
  defp literal("\"" <> rest, acc), do: literal_suffix(IO.iodata_to_binary(Enum.reverse(acc)), rest)
  defp literal("\\t" <> rest, acc), do: literal(rest, ["\t" | acc])
  defp literal("\\b" <> rest, acc), do: literal(rest, ["\b" | acc])
  defp literal("\\n" <> rest, acc), do: literal(rest, ["\n" | acc])
  defp literal("\\r" <> rest, acc), do: literal(rest, ["\r" | acc])
  defp literal("\\f" <> rest, acc), do: literal(rest, ["\f" | acc])
  defp literal("\\\"" <> rest, acc), do: literal(rest, ["\"" | acc])
  defp literal("\\'" <> rest, acc), do: literal(rest, ["'" | acc])
  defp literal("\\\\" <> rest, acc), do: literal(rest, ["\\" | acc])

  defp literal(<<"\\u", h::binary-size(4), rest::binary>>, acc), do: hex_char(h, rest, acc)
  defp literal(<<"\\U", h::binary-size(8), rest::binary>>, acc), do: hex_char(h, rest, acc)

  defp literal(<<c::utf8, rest::binary>>, acc) when c != ?\\, do: literal(rest, [<<c::utf8>> | acc])
  defp literal(_, _), do: :error

  defp hex_char(h, rest, acc) do
    case Integer.parse(h, 16) do
      {cp, ""} when cp in 0..0xD7FF or cp in 0xE000..0x10FFFF -> literal(rest, [<<cp::utf8>> | acc])
      _ -> :error
    end
  end

  defp literal_suffix(lex, "^^" <> rest) do
    case iri_term(rest) do
      {:ok, {:iri, dt}, tail} -> {:ok, {:literal, lex, dt, nil}, tail}
      :error -> :error
    end
  end

  defp literal_suffix(lex, "@" <> rest) do
    case Regex.run(~r/\A([A-Za-z]+(?:-[A-Za-z0-9]+)*)/, rest) do
      [_, lang] -> {:ok, {:literal, lex, nil, lang}, String.replace_prefix(rest, lang, "")}
      _ -> :error
    end
  end

  defp literal_suffix(lex, rest), do: {:ok, {:literal, lex, nil, nil}, rest}
end
