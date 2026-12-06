# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.Security.SpecCheckTest do
  use ExUnit.Case, async: true

  alias AshR2RML.Mapping.SubjectMap
  alias AshR2RML.Refusal
  alias AshR2RML.Security.SpecCheck

  defmodule PreDomain do
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      allow_unregistered? true
    end
  end

  defmodule CleanPerson do
    use Ash.Resource,
      domain: nil,
      data_layer: Ash.DataLayer.Ets,
      extensions: [AshR2RML.Resource]

    actions do
      defaults [:read]
    end

    attributes do
      uuid_primary_key :id
      attribute :name, :string, allow_nil?: false, public?: true
    end

    r2rml do
      table_name("clean_people")
      class("https://schema.org/Person")
      subject template: "urn:uuid:{id}"
      property(:name, "http://xmlns.com/foaf/0.1/name")
    end
  end

  defmodule SensitivePerson do
    use Ash.Resource,
      domain: nil,
      data_layer: Ash.DataLayer.Ets,
      extensions: [AshR2RML.Resource]

    actions do
      defaults [:read]
    end

    attributes do
      uuid_primary_key :id
      attribute :national_id, :string, allow_nil?: false, public?: true, sensitive?: true
      attribute :name, :string, public?: true
    end

    identities do
      identity :by_national_id, [:national_id], pre_check_with: AshR2RML.Security.SpecCheckTest.PreDomain
    end

    r2rml do
      table_name("sensitive_people")
      class("https://schema.org/Person")
      subject template: "urn:uuid:{id}"
      property(:name, "http://xmlns.com/foaf/0.1/name")
    end
  end

  defp mapping_for(resource) do
    {:ok, bundle} = AshR2RML.Compiler.compile_resources(resource)
    [mapping] = bundle.resources
    mapping
  end

  test "public check_spec_sensitive/4 passes a clean mapping" do
    assert :ok = SpecCheck.check_spec_sensitive([], mapping_for(CleanPerson), CleanPerson, false)
  end

  # The compile-time admission gate (`AshR2RML.Security.sanitize_mapping` via
  # `compile_resources`) refuses a sensitive attribute in the subject map outright, so the
  # admitted mapping is built on a clean subject and the spec under test swaps the subject
  # map to reference the sensitive attribute -- exercising SpecCheck directly, in isolation.
  defp sensitive_template_mapping do
    mapping = mapping_for(SensitivePerson)
    %{mapping | subject_map: %SubjectMap{strategy: :template, value: "urn:uuid:{national_id}"}}
  end

  test "public check_spec_sensitive/4 refuses a sensitive subject template with the pre-move value" do
    {:error, refusal} = SpecCheck.check_spec_sensitive([], sensitive_template_mapping(), SensitivePerson, false)

    assert %Refusal{code: :REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION} = refusal
    assert refusal.evidence.attribute == "national_id"
    assert refusal.detail =~ "cannot be used in a subject template without allow_sensitive: true"
  end

  test "public check_spec_sensitive/4 refuses a sensitive subject column with the same value" do
    column_mapping = %{sensitive_template_mapping() | subject_map: %SubjectMap{strategy: :column, value: "national_id"}}

    {:error, refusal} = SpecCheck.check_spec_sensitive([], column_mapping, SensitivePerson, false)

    assert %Refusal{code: :REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION} = refusal
    assert refusal.evidence.attribute == "national_id"
    assert refusal.detail =~ "cannot be used in a subject column without allow_sensitive: true"
  end

  test "allow_sensitive: true admits the sensitive mapping" do
    assert :ok = SpecCheck.check_spec_sensitive([], sensitive_template_mapping(), SensitivePerson, true)
  end
end
