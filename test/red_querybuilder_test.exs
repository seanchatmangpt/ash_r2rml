# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.RedQueryBuilderTest do
  @moduledoc """
  Red-before-green courts for audit findings H16 (build_ash_query action/validity) and
  H17 (Lowering kind detection over Ash.Type.NewType).
  """
  use ExUnit.Case, async: false

  alias AshR2RML.Mapping.{Datatype, LogicalTable, ObjectMap, PredicateObjectMap, Resource, SubjectMap}
  alias AshR2RML.QueryBuilder
  alias AshR2RML.QueryBuilder.Plan
  alias AshR2RML.Refusal

  @ex "urn:uuid:"
  @s "http://schema.org/"
  @xsd_integer "http://www.w3.org/2001/XMLSchema#integer"

  defmodule Dom do
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      resource AshR2RML.RedQueryBuilderTest.Item
      resource AshR2RML.RedQueryBuilderTest.Vault
      resource AshR2RML.RedQueryBuilderTest.Guarded
      resource AshR2RML.RedQueryBuilderTest.Plain
      resource AshR2RML.RedQueryBuilderTest.Holder
    end
  end

  defmodule Vault do
    use Ash.Resource, domain: AshR2RML.RedQueryBuilderTest.Dom, data_layer: Ash.DataLayer.Ets

    ets do
      private?(false)
    end

    actions do
      defaults [:read]
    end

    attributes do
      attribute :code, :string, primary_key?: true, allow_nil?: false, public?: true
      attribute :secret, :string, sensitive?: true, public?: true
    end
  end

  defmodule Guarded do
    use Ash.Resource,
      domain: AshR2RML.RedQueryBuilderTest.Dom,
      data_layer: Ash.DataLayer.Ets,
      authorizers: [Ash.Policy.Authorizer]

    ets do
      private?(false)
    end

    actions do
      defaults [:read]
    end

    policies do
      policy always() do
        authorize_if always()
      end
    end

    field_policies do
      field_policy :hidden do
        authorize_if always()
      end
    end

    attributes do
      attribute :code, :string, primary_key?: true, allow_nil?: false, public?: true
      attribute :hidden, :string, public?: true
    end
  end

  defmodule Plain do
    use Ash.Resource, domain: AshR2RML.RedQueryBuilderTest.Dom, data_layer: Ash.DataLayer.Ets

    ets do
      private?(false)
    end

    actions do
      defaults [:read]
    end

    attributes do
      attribute :code, :string, primary_key?: true, allow_nil?: false, public?: true
      attribute :label, :string, public?: true
    end
  end

  defmodule Holder do
    use Ash.Resource, domain: AshR2RML.RedQueryBuilderTest.Dom, data_layer: Ash.DataLayer.Ets

    ets do
      private?(false)
    end

    actions do
      defaults [:read]
    end

    attributes do
      attribute :code, :string, primary_key?: true, allow_nil?: false, public?: true
    end

    relationships do
      belongs_to :vault, AshR2RML.RedQueryBuilderTest.Vault,
        source_attribute: :vault_code,
        destination_attribute: :code,
        attribute_type: :string,
        public?: true

      belongs_to :guarded, AshR2RML.RedQueryBuilderTest.Guarded,
        source_attribute: :guarded_code,
        destination_attribute: :code,
        attribute_type: :string,
        public?: true

      belongs_to :plain, AshR2RML.RedQueryBuilderTest.Plain,
        source_attribute: :plain_code,
        destination_attribute: :code,
        attribute_type: :string,
        public?: true
    end
  end

  defmodule Score do
    use Ash.Type.NewType, subtype_of: :integer
  end

  defmodule Item do
    use Ash.Resource, domain: AshR2RML.RedQueryBuilderTest.Dom, data_layer: Ash.DataLayer.Ets

    ets do
      private?(false)
    end

    actions do
      defaults [:read]

      create :create do
        primary? true
        accept [:code, :plain, :wrapped]
      end
    end

    attributes do
      attribute :code, :string, primary_key?: true, allow_nil?: false, public?: true
      attribute :plain, :integer, public?: true
      attribute :wrapped, AshR2RML.RedQueryBuilderTest.Score, public?: true
    end
  end

  defp int_dt, do: %Datatype{ash_type: :integer, rdf_datatype: @xsd_integer}

  defp mapping do
    pom = fn attr, pred ->
      %PredicateObjectMap{
        attribute: attr,
        predicate_iri: @s <> pred,
        object_map: %ObjectMap{strategy: :column, value: Atom.to_string(attr), datatype: int_dt()}
      }
    end

    %Resource{
      ash_resource: Item,
      logical_table: %LogicalTable{table_name: "item"},
      subject_map: %SubjectMap{strategy: :template, value: @ex <> "item-{code}"},
      class_iris: [@s <> "Thing"],
      identities: [[:code]],
      predicate_object_maps: [pom.(:plain, "plain"), pom.(:wrapped, "wrapped")]
    }
  end

  defp valid_query?({:ok, %Ash.Query{valid?: true}}), do: true
  defp valid_query?(_), do: false

  describe "H16 build_ash_query validation" do
    test "H16 control: the primary read action builds a valid query" do
      assert valid_query?(QueryBuilder.build_ash_query(mapping(), %Plan{}, domain: Dom))
    end

    test "H16 an unknown :action is a typed Refusal, not an invalid Ash.Query" do
      result = QueryBuilder.build_ash_query(mapping(), %Plan{}, domain: Dom, action: :no_such_action)
      assert {:error, %Refusal{}} = result
    end

    test "H16 a non-read :action is a typed Refusal, not a query" do
      result = QueryBuilder.build_ash_query(mapping(), %Plan{}, domain: Dom, action: :create)
      assert {:error, %Refusal{}} = result
    end
  end

  describe "W8 window and bound laws" do
    @all_caps %{filter: true, sort: true, limit: true, offset: true}

    test "W8a limit/sort are not pushed when the filter cannot be pushed (fails before: window? ignored caps.filter)" do
      plan = %Plan{filter: {:gte, :plain, 5}, sort: [{:plain, :asc}], limit: 3}
      caps = %{@all_caps | filter: false}
      expr = {:expression, :plain}

      refute QueryBuilder.window?(plan, caps, expr)
      assert QueryBuilder.window?(plan, @all_caps, expr)
      assert QueryBuilder.window?(%Plan{sort: [{:plain, :asc}], limit: 3}, caps, nil)
    end

    test "W8a real query: pushed filter keeps its sort and window on ETS" do
      assert {:ok, q} = QueryBuilder.build_ash_query(mapping(), plan(:plain), domain: Dom)
      assert q.sort == [plain: :asc]
      assert q.limit == 3
    end

    test "W8b the max_rows + 1 bound is a real limit when the layer pushes limits" do
      assert {:ok, q} = QueryBuilder.build_ash_query(mapping(), %Plan{}, domain: Dom, max_rows: 7)
      assert q.limit == 8
    end

    test "W8b a layer that cannot push limits leaves the query unlimited (caller enforces the bound)" do
      {:ok, q} = QueryBuilder.build_ash_query(mapping(), %Plan{}, domain: Dom)
      assert QueryBuilder.maybe_limit(Ash.Query.limit(q, 99), false, 8).limit == 99
      assert QueryBuilder.maybe_limit(q, false, 8).limit == q.limit
      assert QueryBuilder.maybe_limit(q, true, 8).limit == 8
    end
  end

  describe "W8c relationship loads" do
    defp holder_mapping do
      %Resource{
        ash_resource: Holder,
        logical_table: %LogicalTable{table_name: "holder"},
        subject_map: %SubjectMap{strategy: :template, value: @ex <> "holder-{code}"},
        class_iris: [@s <> "Thing"],
        identities: [[:code]],
        predicate_object_maps: []
      }
    end

    test "a relationship to a resource with a sensitive attribute is refused" do
      plan = %Plan{needed_relationships: [:vault]}

      assert {:error, %Refusal{code: :REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION}} =
               QueryBuilder.build_ash_query(holder_mapping(), plan, domain: Dom)
    end

    test "a relationship to a resource with field policies is refused" do
      plan = %Plan{needed_relationships: [:guarded]}

      assert {:error, %Refusal{code: :REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION}} =
               QueryBuilder.build_ash_query(holder_mapping(), plan, domain: Dom)
    end

    test "control: a relationship to a plain resource still loads" do
      plan = %Plan{needed_relationships: [:plain]}
      assert {:ok, %Ash.Query{valid?: true}} = QueryBuilder.build_ash_query(holder_mapping(), plan, domain: Dom)
    end
  end

  describe "H17 NewType kind detection" do
    # Lowering is a no-op (the engine evaluates the whole query); the NewType law now lives in
    # build_ash_query: a filter+sort window over a NewType attribute builds a valid query
    # exactly like the plain integer.
    defp plan(attr) do
      %Plan{filter: {:gte, attr, 5}, sort: [{attr, :asc}], limit: 3, needed_attributes: [attr]}
    end

    @sparql "SELECT ?x WHERE { ?e <#{@s}plain> ?x . FILTER(?x >= 5) } ORDER BY ?x LIMIT 3"

    test "H17 lowering always falls back to the engine for plain and NewType attributes" do
      assert QueryBuilder.lower(@sparql, [{Item, mapping()}]) == :fallback

      wrapped = String.replace(@sparql, "plain", "wrapped")
      assert QueryBuilder.lower(wrapped, [{Item, mapping()}]) == :fallback
    end

    test "H17 control: a plain :integer attribute builds a valid filtered, sorted query" do
      assert {:ok, %Ash.Query{valid?: true} = q} = QueryBuilder.build_ash_query(mapping(), plan(:plain), domain: Dom)
      assert q.sort == [plain: :asc]
      assert q.filter != nil
    end

    test "H17 a NewType over :integer builds exactly like the plain integer" do
      assert {:ok, %Ash.Query{valid?: true} = q} =
               QueryBuilder.build_ash_query(mapping(), plan(:wrapped), domain: Dom)

      assert q.sort == [wrapped: :asc]
      assert q.filter != nil
    end
  end
end
