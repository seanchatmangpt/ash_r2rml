# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.RenderersIriInjectionTest do
  use ExUnit.Case, async: true

  alias AshR2RML.Mapping.{Bundle, GraphMap, ObjectMap}
  alias AshR2RML.Refusal

  defmodule Entity do
    use Ash.Resource,
      domain: nil,
      data_layer: Ash.DataLayer.Ets,
      extensions: [AshR2RML.Resource]

    attributes do
      uuid_primary_key :id
      attribute :label, :string, allow_nil?: false, public?: true
    end

    r2rml do
      table_name("iri_injection_entities")
      class("http://xmlns.com/foaf/0.1/Person")
      subject template: "urn:uuid:{id}"
      property(:label, "http://www.w3.org/2000/01/rdf-schema#label")
    end
  end

  defp mapping do
    {:ok, mapping} = AshR2RML.mapping_result(Entity)
    mapping
  end

  defp render(mapping), do: AshR2RML.R2RML.render(%Bundle{resources: [mapping]})

  # Skips Terms.validate/1 so iri!/1 is the only guard reached.
  defp render_unvalidated(mapping) do
    AshR2RML.R2RML.render_bundle(AshR2RML.Mapping.normalize(%Bundle{resources: [mapping]}))
  end

  @bad_iris [
    "urn:uuid:p> ; rr:objectMap [] <urn:uuid:evil",
    "urn:uuid:has space",
    "urn:uuid:quo\"te",
    "urn:uuid:g>\n<urn:uuid:evil"
  ]

  defp with_first_pom(m, fun) do
    [first | rest] = m.predicate_object_maps
    %{m | predicate_object_maps: [fun.(first) | rest]}
  end

  test "iri!/1 throws a typed refusal for every illegal IRIREF character" do
    for bad <- @bad_iris do
      assert {:iri_refused, %Refusal{code: :REFUSED_INVALID_TERM_MAP}} =
               catch_throw(AshR2RML.R2RML.iri!(bad))
    end

    assert {:iri_refused, %Refusal{}} = catch_throw(AshR2RML.R2RML.iri!(:not_a_binary))
  end

  test "iri!/1 passes legal IRIs through unchanged" do
    for ok <- [
          "urn:sha256:" <> String.duplicate("ab12", 16),
          "urn:uuid:a%20b%2Fc",
          "urn:uuid:doc#frag"
        ] do
      assert AshR2RML.R2RML.iri!(ok) == ok
    end
  end

  test "predicate IRI payload reaches iri!/1 (no Terms.validate) and is refused" do
    for bad <- @bad_iris do
      m = with_first_pom(mapping(), &%{&1 | predicate_iri: bad})
      assert {:error, %Refusal{code: :REFUSED_INVALID_TERM_MAP}} = render_unvalidated(m)
    end
  end

  test "constant object IRI payload reaches iri!/1 and is refused" do
    m =
      with_first_pom(mapping(), fn pom ->
        object = %ObjectMap{strategy: :constant, term_type: :iri, value: "urn:uuid:o> . <urn:uuid:evil"}
        %{pom | object_map: object}
      end)

    assert {:error, %Refusal{code: :REFUSED_INVALID_TERM_MAP}} = render_unvalidated(m)
  end

  test "graph constant IRI payload reaches iri!/1 and is refused" do
    m = %{mapping() | graph_maps: [%GraphMap{strategy: :constant, value: "urn:uuid:g>\n<urn:uuid:evil"}]}
    assert {:error, %Refusal{code: :REFUSED_INVALID_TERM_MAP}} = render_unvalidated(m)
  end

  test "legal predicate IRI with urn:sha256: prefix, %XX and #frag renders through iri!/1" do
    legal = "urn:sha256:" <> String.duplicate("ab12", 16) <> "%20x#frag"
    m = with_first_pom(mapping(), &%{&1 | predicate_iri: legal})
    assert {:ok, body} = render_unvalidated(m)
    assert body =~ "rr:predicate <#{legal}>;"
  end

  test "legal IRIs render unchanged inside angle brackets" do
    assert {:ok, ttl} = render(mapping())
    assert ttl =~ "rr:predicate <http://www.w3.org/2000/01/rdf-schema#label>;"
    assert ttl =~ "rr:class <http://xmlns.com/foaf/0.1/Person>"
    assert ttl =~ "<#AshR2RML_RenderersIriInjectionTest_Entity> a rr:TriplesMap ;"
  end
end
