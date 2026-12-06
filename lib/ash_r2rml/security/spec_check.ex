# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.Security.SpecCheck do
  @moduledoc """
  Oracle-free, row-independent spec-sensitivity admission for OBDA materialization.

  These functions were moved verbatim out of `AshR2RML.OBDA.InMemory` (which is on the
  Popcorn-profile reject list in `mix.exs`) and made public so the FMAM Aleph's Interior B
  can run the same admission check under `FMAM_POPCORN=1`. Every function here is a pure
  function of the mapping IR (`AshR2RML.Mapping.*`) and the Ash resource's attribute
  metadata (`Ash.Resource.Info`): no filesystem access, no sockets, no shell-outs, no HTTP
  client, no ports — host-I/O-free by construction, so the verdict is identical for host
  and Popcorn builds.
  """

  alias AshR2RML.Mapping.{GraphMap, ObjectMap, PredicateObjectMap, ReferenceObjectMap, Resource, SubjectMap}
  alias AshR2RML.Refusal

  # Static, row-independent: the verdict must not depend on whether any row matched, otherwise a
  # `subject_iri` point lookup distinguishes "exists but forbidden" (refusal) from "missing" (empty).
  def check_spec_sensitive(_rows, %Resource{} = mapping_resource, ash_resource, allow_sensitive?) do
    allow_sensitive? = allow_sensitive? === true

    with :ok <- check_subject_sensitive(mapping_resource.subject_map, ash_resource, allow_sensitive?),
         :ok <- check_joins_sensitive(mapping_resource.reference_object_maps, ash_resource, allow_sensitive?),
         :ok <- check_predicates_sensitive(mapping_resource, ash_resource, allow_sensitive?) do
      check_graphs_sensitive(mapping_resource, ash_resource, allow_sensitive?)
    end
  end

  def check_predicates_sensitive(%Resource{} = mapping, ash_resource, allow_sensitive?) do
    Enum.find_value(mapping.predicate_object_maps, :ok, fn
      %PredicateObjectMap{object_map: %ObjectMap{strategy: :template, term_type: :iri, value: template}} ->
        with :ok <- check_object_template_fields(template, ash_resource),
             :ok <-
               check_subject_sensitive(
                 %SubjectMap{strategy: :template, value: template},
                 ash_resource,
                 allow_sensitive?
               ) do
          nil
        end

      %PredicateObjectMap{attribute: attribute, object_map: %ObjectMap{strategy: strategy}}
      when not is_nil(attribute) and strategy not in [:template, :constant] and not allow_sensitive? ->
        if sensitive_attribute?(ash_resource, attribute) or field_sensitive?(ash_resource, to_string(attribute)) do
          {:error,
           Refusal.new(
             :REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION,
             ash_resource,
             "attribute #{inspect(attribute)} is marked sensitive?: true on the Ash resource and cannot be materialized into the RDF graph without allow_sensitive: true",
             %{attribute: attribute}
           )}
        end

      _ ->
        nil
    end)
  end

  # Object-template placeholders must be real attributes: a calculation (e.g. an AshCloak
  # decrypt-by-default calculation) would otherwise leak through an IRI without any sensitivity check.
  def check_object_template_fields(template, ash_resource) do
    fields = template_fields(template)
    attribute_names = ash_resource |> Ash.Resource.Info.attributes() |> MapSet.new(&Atom.to_string(&1.name))

    case Enum.reject(fields, &MapSet.member?(attribute_names, &1)) do
      [] ->
        :ok

      non_attributes ->
        {:error,
         Refusal.new(
           :REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION,
           ash_resource,
           "object template references non-attribute fields #{inspect(non_attributes)}; only real attributes may appear in IRI templates",
           %{fields: non_attributes, template: template}
         )}
    end
  end

  def template_fields(template) do
    ~r/\{([^}]+)\}/ |> Regex.scan(template, capture: :all_but_first) |> List.flatten()
  end

  def check_graphs_sensitive(_mapping, _ash_resource, true), do: :ok

  def check_graphs_sensitive(%Resource{} = mapping, ash_resource, false) do
    all_maps =
      mapping.graph_maps ++
        mapping.subject_map.graph_maps ++
        Enum.flat_map(mapping.predicate_object_maps, &(&1.graph_maps ++ &1.object_map.graph_maps)) ++
        Enum.flat_map(mapping.reference_object_maps, & &1.graph_maps)

    Enum.find_value(all_maps, :ok, fn
      %GraphMap{strategy: strategy, value: value} when strategy in [:template, :column] ->
        case check_subject_sensitive(%SubjectMap{strategy: strategy, value: value}, ash_resource, false) do
          :ok -> nil
          error -> error
        end

      _ ->
        nil
    end)
  end

  def check_subject_sensitive(_subject_map, _ash_resource, true), do: :ok

  def check_subject_sensitive(%SubjectMap{strategy: :template, value: template}, ash_resource, false) do
    ~r/\{([a-zA-Z0-9_]+)\}/
    |> Regex.scan(template, capture: :all_but_first)
    |> Enum.map(fn [field] -> field end)
    |> check_fields_sensitive(ash_resource, "subject template")
  end

  def check_subject_sensitive(%SubjectMap{strategy: :column, value: column}, ash_resource, false) do
    check_fields_sensitive([to_string(column)], ash_resource, "subject column")
  end

  def check_subject_sensitive(_subject_map, _ash_resource, false), do: :ok

  def check_joins_sensitive(_references, _ash_resource, true), do: :ok

  def check_joins_sensitive(references, ash_resource, false) do
    with :ok <-
           references
           |> Enum.flat_map(fn %ReferenceObjectMap{joins: joins} -> Enum.map(joins, &to_string(&1.child)) end)
           |> check_fields_sensitive(ash_resource, "join child column") do
      check_parent_joins_sensitive(references)
    end
  end

  # V2611-074: the join parent column lives on the parent resource and is checked there
  # (mirrors `AshR2RML.Security`); a parent that is not a loadable Ash resource is skipped,
  # never a crash.
  def check_parent_joins_sensitive(references) do
    Enum.find_value(references, :ok, fn %ReferenceObjectMap{parent_resource: parent, joins: joins} ->
      if ash_resource?(parent) do
        case check_fields_sensitive(Enum.map(joins, &to_string(&1.parent)), parent, "join parent column") do
          :ok -> nil
          error -> error
        end
      else
        nil
      end
    end)
  end

  def ash_resource?(mod) when is_atom(mod) and not is_nil(mod),
    do: Code.ensure_loaded?(mod) and Ash.Resource.Info.resource?(mod)

  def ash_resource?(_), do: false

  # Resolved by attribute name OR `source` rename, without minting atoms: a sensitive attribute
  # must not escape the check because a join names it by its storage column.
  def field_sensitive?(ash_resource, field) do
    ash_resource
    |> Ash.Resource.Info.attributes()
    |> Enum.any?(fn attr ->
      attr.sensitive? == true and
        (Atom.to_string(attr.name) == field or (not is_nil(attr.source) and to_string(attr.source) == field))
    end)
  end

  def check_fields_sensitive(fields, ash_resource, where) do
    case Enum.find(fields, &field_sensitive?(ash_resource, &1)) do
      nil ->
        :ok

      field ->
        {:error,
         Refusal.new(
           :REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION,
           ash_resource,
           "attribute #{inspect(field)} is marked sensitive?: true on the Ash resource and cannot be used in a #{where} without allow_sensitive: true",
           %{attribute: field}
         )}
    end
  end

  def sensitive_attribute?(ash_resource, attribute) do
    case Ash.Resource.Info.attribute(ash_resource, attribute) do
      %{sensitive?: true} -> true
      _ -> false
    end
  end
end
