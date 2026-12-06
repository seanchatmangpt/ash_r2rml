# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.SubjectLookupNoOracleTest do
  @moduledoc """
  A constant-subject (`subject_iri`) lookup must not reveal whether the subject exists:
  a forbidden (sensitive-mapped) lookup refuses identically for an existing and a missing
  subject, and `allow_sensitive` is fail-closed (only literal `true` opts in).
  """
  use ExUnit.Case, async: false

  alias AshR2RML.Mapping.{
    Datatype,
    GraphMap,
    JoinCondition,
    LogicalTable,
    ObjectMap,
    PredicateObjectMap,
    ReferenceObjectMap,
    Resource,
    SubjectMap
  }

  alias AshR2RML.OBDA
  alias AshR2RML.OBDA.InMemory
  alias AshR2RML.{Error, Refusal}

  @name_pred "https://schema.org/name"
  @ssn_pred "https://schema.org/identifier"
  @string "http://www.w3.org/2001/XMLSchema#string"

  defmodule Domain do
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      resource AshR2RML.SubjectLookupNoOracleTest.Person
      resource AshR2RML.SubjectLookupNoOracleTest.PublicPerson
    end
  end

  defmodule Person do
    use Ash.Resource,
      domain: AshR2RML.SubjectLookupNoOracleTest.Domain,
      data_layer: Ash.DataLayer.Ets

    ets do
      private?(true)
    end

    actions do
      defaults([:read, create: [:name, :ssn]])
    end

    attributes do
      uuid_primary_key(:id)
      attribute(:name, :string, allow_nil?: false, public?: true)
      attribute(:ssn, :string, allow_nil?: false, public?: true, sensitive?: true)
    end
  end

  defmodule PublicPerson do
    use Ash.Resource,
      domain: AshR2RML.SubjectLookupNoOracleTest.Domain,
      data_layer: Ash.DataLayer.Ets

    ets do
      private?(false)
    end

    actions do
      defaults([:read, :destroy, create: [:name, :ssn]])
    end

    attributes do
      uuid_primary_key(:id)
      attribute(:name, :string, allow_nil?: false, public?: true)
      attribute(:ssn, :string, allow_nil?: false, public?: true, sensitive?: true)
    end
  end

  @existing "urn:uuid:123-45-6789"
  @missing "urn:uuid:000-00-0000"
  @missing_uuid "urn:uuid:00000000-0000-0000-0000-000000000000"

  setup do
    PublicPerson
    |> Ash.read!(domain: Domain)
    |> Enum.each(&Ash.destroy!(&1, domain: Domain))

    person =
      Person
      |> Ash.Changeset.for_create(:create, %{name: "Ada", ssn: "123-45-6789"}, domain: Domain)
      |> Ash.create!(domain: Domain)

    public_person =
      PublicPerson
      |> Ash.Changeset.for_create(:create, %{name: "Ada", ssn: "123-45-6789"}, domain: Domain)
      |> Ash.create!(domain: Domain)

    mapping = %Resource{
      ash_resource: Person,
      logical_table: %LogicalTable{table_name: "people"},
      subject_map: %SubjectMap{strategy: :template, value: "urn:uuid:{ssn}"},
      predicate_object_maps: [],
      reference_object_maps: [],
      identities: [[:id]]
    }

    {:ok, mapping: mapping, person: person, public_person: public_person}
  end

  defp lookup(mapping, iri, extra \\ []) do
    InMemory.materialize(mapping.ash_resource, mapping, [domain: Domain, subject_iri: iri] ++ extra)
  end

  defp id_mapping(resource, poms, classes \\ []) do
    %Resource{
      ash_resource: resource,
      logical_table: %LogicalTable{table_name: "people"},
      subject_map: %SubjectMap{strategy: :template, value: "urn:uuid:{id}"},
      class_iris: classes,
      predicate_object_maps: poms,
      reference_object_maps: [],
      identities: [[:id]]
    }
  end

  defp column_pom(attr, pred) do
    %PredicateObjectMap{
      attribute: attr,
      predicate_iri: pred,
      object_map: %ObjectMap{
        strategy: :column,
        value: Atom.to_string(attr),
        datatype: %Datatype{ash_type: Ash.Type.String, rdf_datatype: @string}
      }
    }
  end

  defp template_iri_pom(template, pred) do
    %PredicateObjectMap{
      attribute: nil,
      predicate_iri: pred,
      object_map: %ObjectMap{
        strategy: :template,
        term_type: :iri,
        value: template
      }
    }
  end

  test "existing and missing subjects refuse identically without allow_sensitive", %{mapping: mapping} do
    assert {:error, %Refusal{} = found} = lookup(mapping, @existing)
    assert {:error, %Refusal{} = missing} = lookup(mapping, @missing)

    assert found.code == :REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION
    assert {missing.code, missing.detail, missing.evidence} == {found.code, found.detail, found.evidence}
  end

  test "existing and missing subjects refuse identically for sensitive template object maps", %{person: person} do
    mapping = id_mapping(Person, [template_iri_pom("urn:uuid:{ssn}", @ssn_pred)])
    existing = "urn:uuid:#{person.id}"

    assert {:error, %Refusal{} = found} = lookup(mapping, existing)
    assert {:error, %Refusal{} = missing} = lookup(mapping, @missing_uuid)

    assert found.code == :REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION
    assert {missing.code, missing.detail, missing.evidence} == {found.code, found.detail, found.evidence}
    assert {:ok, %MapSet{}} = lookup(mapping, existing, allow_sensitive: true)
  end

  test "existing and missing subjects refuse identically for sensitive column predicate maps even under tight max_triples",
       %{person: person} do
    mapping =
      id_mapping(
        Person,
        [column_pom(:name, @name_pred), column_pom(:ssn, @ssn_pred)],
        ["https://schema.org/Person"]
      )

    existing = "urn:uuid:#{person.id}"

    assert {:error, %Refusal{} = found} = lookup(mapping, existing, max_triples: 1)
    assert {:error, %Refusal{} = missing} = lookup(mapping, @missing_uuid, max_triples: 1)

    assert found.code == :REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION
    assert {missing.code, missing.detail, missing.evidence} == {found.code, found.detail, found.evidence}
  end

  test "falsifier: non-boolean allow_sensitive values stay fail-closed", %{mapping: mapping} do
    for bad <- [nil, "true", 1, :yes, [true], %{allow: true}], iri <- [@existing, @missing] do
      assert {:error, %Refusal{code: :REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION}} =
               lookup(mapping, iri, allow_sensitive: bad)
    end
  end

  test "OBDA.query point lookup refuses identically and keeps allow_sensitive/allow_sensitive? literal-true", %{
    public_person: person
  } do
    mapping = %{
      id_mapping(
        PublicPerson,
        [template_iri_pom("urn:uuid:{ssn}", @ssn_pred)],
        ["https://schema.org/Person"]
      )
      | identities: [[:id], [:ssn]]
    }

    existing = "urn:uuid:#{person.id}"
    query_for = fn iri -> "SELECT ?o WHERE { <#{iri}> <#{@ssn_pred}> ?o }" end

    assert {:error, %Error{} = found} = OBDA.query([{PublicPerson, mapping}], query_for.(existing), domain: Domain)

    assert {:error, %Error{} = missing} =
             OBDA.query([{PublicPerson, mapping}], query_for.(@missing_uuid), domain: Domain)

    assert found.code == :REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION
    assert {missing.code, missing.details} == {found.code, found.details}

    for bad <- [nil, "true", 1, :yes, [true]], key <- [:allow_sensitive, :allow_sensitive?] do
      assert {:error, %Error{code: :REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION}} =
               OBDA.query([{PublicPerson, mapping}], query_for.(existing), [{:domain, Domain}, {key, bad}])
    end

    assert {:error, %Error{code: :REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION}} =
             OBDA.query([{PublicPerson, mapping}], query_for.(existing),
               domain: Domain,
               allow_sensitive?: false,
               allow_sensitive: true
             )

    assert {:ok, %OBDA.Result{bindings: [%{"o" => "urn:uuid:123-45-6789"}]}} =
             OBDA.query([{PublicPerson, mapping}], query_for.(existing), domain: Domain, allow_sensitive?: true)

    assert {:ok, %OBDA.Result{bindings: []}} =
             OBDA.query([{PublicPerson, mapping}], query_for.(@missing_uuid), domain: Domain, allow_sensitive: true)
  end

  test "existing and missing subjects refuse identically for sensitive graph maps and joins", %{person: person} do
    existing = "urn:uuid:#{person.id}"

    graph_mapping = %{
      id_mapping(Person, [column_pom(:name, @name_pred)])
      | graph_maps: [%GraphMap{strategy: :template, value: "urn:uuid:{ssn}"}]
    }

    assert {:error, %Refusal{} = found_graph} = lookup(graph_mapping, existing)
    assert {:error, %Refusal{} = missing_graph} = lookup(graph_mapping, @missing_uuid)
    assert found_graph.code == :REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION

    assert {missing_graph.code, missing_graph.detail, missing_graph.evidence} ==
             {found_graph.code, found_graph.detail, found_graph.evidence}

    join_mapping = %{
      id_mapping(Person, [column_pom(:name, @name_pred)])
      | reference_object_maps: [
          %ReferenceObjectMap{
            relationship: :self,
            predicate_iri: "https://schema.org/knows",
            parent_resource: Person,
            joins: [%JoinCondition{child: "ssn", parent: "id"}]
          }
        ]
    }

    assert {:error, %Refusal{} = found_join} = lookup(join_mapping, existing)
    assert {:error, %Refusal{} = missing_join} = lookup(join_mapping, @missing_uuid)
    assert found_join.code == :REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION

    assert {missing_join.code, missing_join.detail, missing_join.evidence} ==
             {found_join.code, found_join.detail, found_join.evidence}
  end

  test "multi-spec lookup checks all specs before reading so prior spec bounds cannot leak existence", %{
    public_person: public_person,
    person: person
  } do
    public_spec =
      {PublicPerson, id_mapping(PublicPerson, [column_pom(:name, @name_pred)], ["https://schema.org/Person"])}

    sensitive_spec = {Person, id_mapping(Person, [column_pom(:ssn, @ssn_pred)])}

    existing_public = "urn:uuid:#{public_person.id}"

    assert {:error, %Refusal{} = found} =
             InMemory.materialize_many([public_spec, sensitive_spec],
               domain: Domain,
               subject_iri: existing_public,
               max_triples: 1
             )

    assert {:error, %Refusal{} = missing} =
             InMemory.materialize_many([public_spec, sensitive_spec],
               domain: Domain,
               subject_iri: @missing_uuid,
               max_triples: 1
             )

    assert found.code == :REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION
    assert {missing.code, missing.detail, missing.evidence} == {found.code, found.detail, found.evidence}

    assert {:ok, %MapSet{}} =
             InMemory.materialize_many([public_spec, sensitive_spec],
               domain: Domain,
               subject_iri: "urn:uuid:#{person.id}",
               allow_sensitive: true
             )
  end

  test "positive control: allow_sensitive: true admits both lookups", %{mapping: mapping} do
    assert {:ok, %MapSet{}} = lookup(mapping, @existing, allow_sensitive: true)
    assert {:ok, %MapSet{}} = lookup(mapping, @missing, allow_sensitive: true)
  end
end
