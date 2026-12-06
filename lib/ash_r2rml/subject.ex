# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.Subject do
  @moduledoc """
  Pure conversion between record key values and subject IRIs for template subject maps.

  `to_iri/2` substitutes percent-encoded attribute values into the subject template
  (byte-identical to `AshR2RML.OBDA.InMemory`: `URI.encode/2` with `URI.char_unreserved?/1`).
  `from_iri/2` inverts the template and refuses any template or IRI whose inversion is not
  exact (the captured values must re-encode to the very same IRI).

  Values are cast through the attribute's `Ash.Type` (type and constraints) in both
  directions when the mapping names an Ash resource. Refusals: `:REFUSED_MISSING_SUBJECT_KEY`
  (nil, `Ash.ForbiddenField`, `Ash.NotLoaded` or absent key), `:REFUSED_INVALID_SUBJECT_IRI`
  (segment fails `Ash.Type.cast_input/3`), `:REFUSED_NON_INVERTIBLE_TEMPLATE` (adjacent
  placeholders, `from_iri/2`).

  Only the `:template` subject strategy is supported; other strategies refuse with
  `:UNSUPPORTED_TERM_TYPE`.

  ## Examples

      iex> alias AshR2RML.Mapping.{LogicalTable, Resource, SubjectMap}
      iex> mapping = %Resource{
      ...>   ash_resource: "Person",
      ...>   logical_table: %LogicalTable{table_name: "people"},
      ...>   subject_map: %SubjectMap{strategy: :template, value: "urn:uuid:{id}"}
      ...> }
      iex> AshR2RML.Subject.to_iri(mapping, %{id: "a b"})
      {:ok, "urn:uuid:a%20b"}
      iex> AshR2RML.Subject.from_iri(mapping, "urn:uuid:a%20b")
      {:ok, %{id: "a b"}}
  """

  alias AshR2RML.Mapping.Resource, as: MappingResource
  alias AshR2RML.Mapping.SubjectMap
  alias AshR2RML.Refusal

  @type source :: MappingResource.t() | module()
  @type segment :: {:lit, String.t()} | {:field, atom()}

  @placeholder ~r/(\{[a-zA-Z0-9_]+\})/

  @doc """
  Builds the subject IRI for `record_or_keys` (struct, map, or keyword list of attribute values).

  Refuses when the subject map is not a template, a template field is missing or nil, or a
  value cannot be rendered as a string.

  ## Collision risk

  For templates that `from_iri/2` refuses with `:REFUSED_NON_INVERTIBLE_TEMPLATE` (adjacent
  placeholders, or a separator between placeholders made only of URI-unreserved characters or
  `%`), `to_iri/2` still renders an IRI. Distinct keys can then render to the same IRI (for
  example `{a}{b}` with `a: "x", b: "yz"` and `a: "xy", b: "z"`). Callers that need an
  injective key-to-IRI mapping must use templates with a reserved separator (such as `/`)
  between placeholders.
  """
  @spec to_iri(source(), struct() | map() | keyword()) ::
          {:ok, String.t()} | {:error, Refusal.t()}
  def to_iri(source, record_or_keys) do
    with {:ok, mapping, template} <- template(source),
         {:ok, segments} <- parse(mapping, template),
         {:ok, iri} <- render(mapping, segments, record_or_keys) do
      check_invertible(mapping, segments, record_or_keys, iri)
    end
  end

  # A key whose IRI from_iri/2 cannot invert back to the same key (e.g. key text ending in a
  # trailing unreserved literal of the template) is refused. Templates that are structurally
  # non-invertible keep their existing to_iri behavior (from_iri refuses those itself).
  defp check_invertible(mapping, segments, record, iri) do
    with :ok <- check_separators(mapping, segments),
         {:ok, captured} <- capture(mapping, segments, iri),
         {:ok, typed} <- cast_values(mapping, captured, iri),
         true <- same_fields?(mapping, segments, record, typed) do
      {:ok, iri}
    else
      {:error, %Refusal{code: :REFUSED_NON_INVERTIBLE_TEMPLATE}} -> {:ok, iri}
      _ -> {:error, non_invertible_key(mapping, iri)}
    end
  end

  defp same_fields?(mapping, segments, record, typed) do
    Enum.all?(segments, fn
      {:field, _} = segment -> render_segment(mapping, segment, record) == render_segment(mapping, segment, typed)
      _ -> true
    end)
  end

  defp non_invertible_key(mapping, iri) do
    refuse(
      mapping,
      :REFUSED_INVALID_SUBJECT_IRI,
      "subject key renders to an IRI that from_iri/2 cannot invert to the same key " <>
        "(ambiguous against a literal of the template)",
      %{iri: iri}
    )
  end

  @doc """
  Inverts the subject template: returns `{:ok, %{field => decoded_value}}` for an IRI that
  `to_iri/2` could have produced, or a refusal for non-invertible templates and mismatches.
  """
  @spec from_iri(source(), String.t()) ::
          {:ok, %{atom() => term()}} | {:error, Refusal.t()}
  def from_iri(source, iri) when is_binary(iri) do
    with {:ok, mapping, template} <- template(source),
         {:ok, segments} <- parse(mapping, template),
         :ok <- check_separators(mapping, segments),
         {:ok, values} <- capture(mapping, segments, iri),
         {:ok, typed} <- cast_values(mapping, values, iri) do
      verify_roundtrip(mapping, segments, typed, iri)
    end
  end

  def from_iri(source, iri) do
    with {:ok, mapping, _template} <- template(source) do
      {:error, refuse(mapping, :REFUSED_INVALID_TERM_MAP, "IRI must be a string", %{iri: iri})}
    end
  end

  @doc """
  Pure admission predicate: `true` only when the subject map term type is `:iri` and no
  predicate/object map or reference object map uses a `:blank_node` term type.
  """
  @spec iri_only?(source()) :: boolean()
  def iri_only?(source), do: check_iri_only(source) == :ok

  @doc """
  Like `iri_only?/1` but returns `{:error, %AshR2RML.Refusal{code: :UNSUPPORTED_TERM_TYPE}}`
  naming the offending term map. Unresolvable resources return the resolution refusal
  (same shape `to_iri/2` returns).
  """
  @spec check_iri_only(source()) :: :ok | {:error, Refusal.t()}
  def check_iri_only(source) do
    with {:ok, %MappingResource{} = mapping} <- resolve(source) do
      case blank_node_site(mapping) do
        nil ->
          :ok

        {where, evidence} ->
          {:error,
           refuse(
             mapping,
             :UNSUPPORTED_TERM_TYPE,
             "blank-node term type configured on #{where}; wire-level admission is IRI-only",
             evidence
           )}
      end
    end
  end

  defp resolve(%MappingResource{} = m), do: {:ok, m}
  defp resolve(resource) when is_atom(resource), do: AshR2RML.Resource.Info.mapping_result(resource)

  defp blank_node_site(%MappingResource{} = m) do
    cond do
      subject_blank?(m.subject_map) ->
        {"subject map", %{term_type: subject_term_type(m.subject_map)}}

      pom = Enum.find(m.predicate_object_maps, &(object_term(&1) == :blank_node)) ->
        {"object map", %{predicate_iri: pom.predicate_iri, term_type: :blank_node}}

      rom = Enum.find(m.reference_object_maps, &(Map.get(&1, :term_type) == :blank_node)) ->
        {"reference object map", %{predicate_iri: rom.predicate_iri, term_type: :blank_node}}

      true ->
        nil
    end
  end

  defp subject_blank?(%SubjectMap{term_type: :iri}), do: false
  defp subject_blank?(_), do: true

  defp subject_term_type(%SubjectMap{term_type: t}), do: t
  defp subject_term_type(_), do: nil

  defp object_term(%{object_map: %{term_type: t}}), do: t
  defp object_term(_), do: nil

  # -- mapping resolution ---------------------------------------------------------------

  defp template(%MappingResource{subject_map: %SubjectMap{strategy: :template, value: t}} = m)
       when is_binary(t),
       do: {:ok, m, t}

  defp template(%MappingResource{subject_map: %SubjectMap{strategy: strategy}} = m) do
    {:error,
     refuse(
       m,
       :UNSUPPORTED_TERM_TYPE,
       "subject strategy #{inspect(strategy)} has no invertible template",
       %{strategy: strategy}
     )}
  end

  defp template(resource) when is_atom(resource) do
    with {:ok, %MappingResource{} = mapping} <- resolve(resource), do: template(mapping)
  end

  # -- template parsing -----------------------------------------------------------------

  @spec parse(MappingResource.t(), String.t()) :: {:ok, [segment()]} | {:error, Refusal.t()}
  # Parsed on every call (no runtime cache): placeholders are resolved against the mapped
  # resource's attributes, so no atom is minted and no template string is retained.
  defp parse(mapping, template) do
    segments =
      @placeholder
      |> Regex.split(template, include_captures: true, trim: true)
      |> Enum.map(&to_segment(mapping, &1))

    if Enum.any?(segments, &(&1 == :error)) do
      {:error, refuse(mapping, :REFUSED_INVALID_TERM_MAP, "unknown template field", %{template: template})}
    else
      {:ok, segments}
    end
  end

  defp to_segment(mapping, chunk) do
    case Regex.run(~r/\A\{([a-zA-Z0-9_]+)\}\z/, chunk, capture: :all_but_first) do
      [name] ->
        with {:ok, field} <- field_atom(mapping, name), do: {:field, field}

      nil ->
        {:lit, chunk}
    end
  end

  # Ash resource mappings: the placeholder must name an attribute of the resource.
  # Mappings without an Ash resource carry no attribute table; only an already-existing
  # atom is accepted there (never minted).
  defp field_atom(%MappingResource{ash_resource: resource}, name)
       when is_atom(resource) and not is_nil(resource) do
    if Ash.Resource.Info.resource?(resource) do
      resource
      |> Ash.Resource.Info.attributes()
      |> Enum.find_value(:error, fn attribute ->
        if Atom.to_string(attribute.name) == name, do: {:ok, attribute.name}
      end)
    else
      existing_atom(name)
    end
  end

  defp field_atom(_mapping, name), do: existing_atom(name)

  defp existing_atom(name) do
    {:ok, String.to_existing_atom(name)}
  rescue
    ArgumentError -> :error
  end

  # -- rendering ------------------------------------------------------------------------

  defp render(mapping, segments, record) do
    segments
    |> Enum.reduce_while({:ok, []}, fn segment, {:ok, acc} ->
      case render_segment(mapping, segment, record) do
        {:ok, text} -> {:cont, {:ok, [text | acc]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> with_ok(fn acc -> acc |> Enum.reverse() |> IO.iodata_to_binary() end)
  end

  defp with_ok({:ok, value}, fun), do: {:ok, fun.(value)}
  defp with_ok({:error, _} = error, _fun), do: error

  defp render_segment(_mapping, {:lit, text}, _record), do: {:ok, text}

  defp render_segment(mapping, {:field, field}, record) do
    with {:ok, value} <- fetch_or_refuse(mapping, record, field),
         {:ok, lexical} <- lexical(mapping, field, value) do
      {:ok, percent_encode(lexical)}
    end
  end

  defp fetch(record, field) do
    value =
      cond do
        is_list(record) -> Keyword.get(record, field)
        is_map(record) -> Map.get(record, field, Map.get(record, Atom.to_string(field)))
        true -> nil
      end

    cond do
      is_nil(value) -> :error
      match?(%Ash.ForbiddenField{}, value) -> :error
      match?(%Ash.NotLoaded{}, value) -> :error
      is_struct(value) and is_nil(String.Chars.impl_for(value)) -> :error
      true -> {:ok, value}
    end
  end

  defp fetch_or_refuse(mapping, record, field) do
    case fetch(record, field) do
      {:ok, _} = ok -> ok
      :error -> {:error, missing(mapping, field)}
    end
  end

  # Ash.Type lexical form: cast the value through the attribute type (when the mapping
  # resolves to an Ash resource attribute), then render with String.Chars.
  defp lexical(mapping, field, value) do
    case attribute(mapping, field) do
      nil ->
        render_string(mapping, field, value)

      %{type: type, constraints: constraints} ->
        with {:ok, cast} when not is_nil(cast) <- Ash.Type.cast_input(type, value, constraints),
             {:ok, cast} <- Ash.Type.apply_constraints(type, cast, constraints),
             {:ok, rendered} <- render_typed(mapping, field, type, cast, value) do
          {:ok, rendered}
        else
          {:error, %Refusal{}} = error ->
            error

          _ ->
            {:error,
             refuse(
               mapping,
               :REFUSED_INVALID_SUBJECT_IRI,
               "subject template field #{inspect(field)} value is not valid for its Ash type",
               %{field: field}
             )}
        end
    end
  end

  # Types adopting AshR2RML.Type with lexical callbacks own their lexical form.
  defp render_typed(mapping, field, type, cast, value) do
    case lexical_module(type) do
      nil ->
        with {:ok, rendered} <- render_string(mapping, field, cast),
             :ok <- check_exact(mapping, field, value, rendered),
             do: {:ok, rendered}

      module ->
        non_empty(mapping, field, module.to_rdf_lexical(cast))
    end
  end

  defp lexical_module(type) do
    resolved = Ash.Type.get_type(type)

    if is_atom(resolved) and not is_nil(resolved) and Code.ensure_loaded?(resolved) and
         function_exported?(resolved, :to_rdf_lexical, 1) and
         function_exported?(resolved, :from_rdf_lexical, 1),
       do: resolved
  end

  # A binary input whose cast lexical differs from it was normalized (trim, case, ...):
  # distinct keys would collapse to one IRI, so the key is refused instead of aliased.
  defp check_exact(_mapping, _field, value, rendered) when not is_binary(value) or value == rendered,
    do: :ok

  defp check_exact(mapping, field, value, rendered),
    do:
      {:error,
       refuse(
         mapping,
         :REFUSED_INVALID_SUBJECT_IRI,
         "subject template field #{inspect(field)} value #{inspect(value)} normalizes to " <>
           "#{inspect(rendered)}; distinct keys must not collapse to one IRI",
         %{field: field, input: value, normalized: rendered}
       )}

  # Only the String.Chars call is guarded, and only against its own protocol error.
  defp render_string(mapping, field, value) do
    non_empty(mapping, field, to_string(value))
  rescue
    Protocol.UndefinedError -> {:error, missing(mapping, field)}
  end

  # An empty lexical never inverts (from_iri refuses an empty capture), so to_iri refuses too.
  defp non_empty(mapping, field, ""),
    do:
      {:error,
       refuse(
         mapping,
         :REFUSED_INVALID_SUBJECT_IRI,
         "subject template field #{inspect(field)} renders as the empty string",
         %{field: field}
       )}

  defp non_empty(_mapping, _field, lexical), do: {:ok, lexical}

  defp attribute(%MappingResource{ash_resource: resource}, field)
       when is_atom(resource) and not is_nil(resource) do
    if Ash.Resource.Info.resource?(resource), do: Ash.Resource.Info.attribute(resource, field)
  end

  defp attribute(_mapping, _field), do: nil

  defp percent_encode(value), do: URI.encode(value, &URI.char_unreserved?/1)

  defp missing(mapping, field) do
    refuse(
      mapping,
      :REFUSED_MISSING_SUBJECT_KEY,
      "subject template field #{inspect(field)} is missing, nil, forbidden or not loaded",
      %{field: field}
    )
  end

  # -- inversion ------------------------------------------------------------------------

  defp check_separators(mapping, segments) do
    adjacent? =
      segments
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.any?(fn [a, b] -> match?({:field, _}, a) and match?({:field, _}, b) end)

    cond do
      adjacent? ->
        {:error,
         refuse(
           mapping,
           :REFUSED_NON_INVERTIBLE_TEMPLATE,
           "subject template has adjacent placeholders with no separator; not invertible",
           %{}
         )}

      separator = ambiguous_separator(segments) ->
        {:error,
         refuse(
           mapping,
           :REFUSED_NON_INVERTIBLE_TEMPLATE,
           "separator #{inspect(separator)} between placeholders consists only of characters that " <>
             "can occur inside an encoded value (URI unreserved or %); first-match split is ambiguous",
           %{separator: separator}
         )}

      true ->
        :ok
    end
  end

  # A literal between two fields that is made only of unreserved characters (or `%`) can
  # also appear inside a percent-encoded value, so splitting on its first occurrence may
  # pick the wrong boundary while still re-encoding to the same IRI.
  defp ambiguous_separator(segments) do
    segments
    |> Enum.chunk_every(3, 1, :discard)
    |> Enum.find_value(fn
      [{:field, _}, {:lit, text}, {:field, _}] -> if encodable_only?(text), do: text
      _ -> nil
    end)
  end

  defp encodable_only?(text),
    do: text != "" and text |> String.to_charlist() |> Enum.all?(&(&1 == ?% or URI.char_unreserved?(&1)))

  defp capture(mapping, segments, iri), do: capture(mapping, segments, iri, iri, %{})

  defp capture(_m, [], "", _iri, acc), do: {:ok, acc}
  defp capture(m, [], _rest, iri, _acc), do: {:error, mismatch(m, iri, "trailing characters")}

  defp capture(m, [{:lit, text} | tail], rest, iri, acc) do
    size = byte_size(text)

    case rest do
      <<^text::binary-size(^size), more::binary>> -> capture(m, tail, more, iri, acc)
      _ -> {:error, mismatch(m, iri, "literal #{inspect(text)} not found")}
    end
  end

  defp capture(m, [{:field, field} | tail], rest, iri, acc) do
    with {:ok, raw, more} <- take(m, tail, rest, iri),
         {:ok, decoded} <- decode(m, raw, iri) do
      capture(m, tail, more, iri, Map.put(acc, field, decoded))
    end
  end

  defp take(m, [], rest, iri), do: nonempty(m, rest, "", iri)

  defp take(m, [{:lit, text} | _], rest, iri) do
    case :binary.match(rest, text) do
      {pos, _len} ->
        <<raw::binary-size(^pos), more::binary>> = rest
        nonempty(m, raw, more, iri)

      :nomatch ->
        {:error, mismatch(m, iri, "separator #{inspect(text)} not found")}
    end
  end

  defp nonempty(m, "", _more, iri), do: {:error, mismatch(m, iri, "empty field capture")}
  defp nonempty(_m, raw, more, _iri), do: {:ok, raw, more}

  defp decode(m, raw, iri) do
    {:ok, URI.decode(raw)}
  rescue
    ArgumentError -> {:error, mismatch(m, iri, "malformed percent-encoding")}
  end

  defp cast_values(mapping, values, iri) do
    Enum.reduce_while(values, {:ok, %{}}, fn {field, raw}, {:ok, acc} ->
      case cast_value(mapping, field, raw) do
        {:ok, value} ->
          {:cont, {:ok, Map.put(acc, field, value)}}

        :error ->
          {:halt,
           {:error,
            refuse(
              mapping,
              :REFUSED_INVALID_SUBJECT_IRI,
              "captured segment for #{inspect(field)} does not cast to its Ash type",
              %{iri: iri, field: field}
            )}}
      end
    end)
  end

  defp cast_value(mapping, field, raw) do
    case attribute(mapping, field) do
      nil ->
        {:ok, raw}

      %{type: type, constraints: constraints} ->
        with {:ok, value} when not is_nil(value) <- parse_lexical(type, raw, constraints),
             {:ok, value} <- Ash.Type.apply_constraints(type, value, constraints) do
          {:ok, value}
        else
          _ -> :error
        end
    end
  end

  defp parse_lexical(type, raw, constraints) do
    case lexical_module(type) do
      nil -> Ash.Type.cast_input(type, raw, constraints)
      module -> module.from_rdf_lexical(raw)
    end
  end

  defp verify_roundtrip(mapping, segments, values, iri) do
    case render(mapping, segments, values) do
      {:ok, ^iri} ->
        {:ok, values}

      _ ->
        {:error,
         refuse(
           mapping,
           :REFUSED_INVALID_TERM_MAP,
           "captured values do not re-encode to the same IRI; template is not invertible here",
           %{iri: iri}
         )}
    end
  end

  defp mismatch(mapping, iri, why) do
    refuse(
      mapping,
      :REFUSED_INVALID_TERM_MAP,
      "IRI does not match subject template: #{why}",
      %{iri: iri}
    )
  end

  defp refuse(%MappingResource{ash_resource: subject}, code, detail, evidence),
    do: Refusal.new(code, subject, detail, evidence)
end
