# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.GraphlawWiring.ErrorTaxonomyTest do
  use ExUnit.Case, async: true

  alias AshR2RML.Error
  alias AshR2RML.Graphlaw
  alias GraphlawEx.Capability.Refusal, as: CapRefusal
  alias GraphlawEx.Error.Class
  alias GraphlawEx.Refusal, as: GraphlawRefusal

  @classes [:blocked_resource, :refused_structure, :refused_identity, :unsupported]

  describe "every GraphlawEx.Refusal code translates into a catalogued AshR2RML.Error" do
    test "code is in the catalog, category agrees with Error.Class, taxonomy class is closed" do
      codes = GraphlawRefusal.codes()
      assert codes != []

      for code <- codes do
        refusal = GraphlawRefusal.new(code)
        err = Graphlaw.translate_refusal(refusal)

        assert %Error{} = err
        assert err.code in Error.codes(), "#{inspect(code)} -> #{inspect(err.code)} not catalogued"
        assert err.details.graphlaw_code == code

        assert err.details.graphlaw_category == Class.of(GraphlawEx.Error.wrap(refusal)),
               "category drift for #{inspect(code)}"

        assert Error.graphlaw_class(err) in @classes
        assert is_binary(err.message) and err.message != ""
      end
    end

    test "translate/1 is idempotent on every translated error" do
      for code <- GraphlawRefusal.codes() do
        err = code |> GraphlawRefusal.new() |> Graphlaw.translate_refusal()
        assert Graphlaw.translate(err) == err
      end
    end
  end

  describe "GraphlawEx public codes keep their identity across the boundary" do
    test "forbidden-category codes surface as the same public code" do
      for code <- [:REFUSED_LEASE_REQUIRED, :REFUSED_RAW_SQL_FORBIDDEN] do
        assert Class.of(code) == :forbidden
        err = code |> CapRefusal.build() |> Graphlaw.translate_refusal()
        assert err.code in Error.codes()
        assert err.details.graphlaw_category == :forbidden
      end
    end

    test "timeouts and fuel exhaustion map to REFUSED_QUERY_TIMEOUT, which is retryable and blocked_resource" do
      for code <- [:call_timeout, :fuel_exhausted] do
        err = code |> GraphlawRefusal.new() |> Graphlaw.translate_refusal()
        assert err.code == :REFUSED_QUERY_TIMEOUT
        assert Error.retryable?(err)
        assert Error.graphlaw_class(err) == :blocked_resource
      end
    end

    test "duckdb failures map to REFUSED_WORKER_CRASHED and are not retryable" do
      err = :duckdb_failure |> GraphlawRefusal.new() |> Graphlaw.translate_refusal()
      assert err.code == :REFUSED_WORKER_CRASHED
      refute Error.retryable?(err)
    end

    test "authority codes are REFUSED_UNAUTHORIZED with the GraphLaw-carried class and :forbidden Ash class" do
      for code <- [:malformed_lease, :lease_not_carried, :trusted_keys_absent] do
        err = code |> CapRefusal.build() |> Graphlaw.translate_refusal()
        assert err.code == :REFUSED_UNAUTHORIZED
        # translated errors carry GraphLaw's own class (refusal table), not a re-derivation
        assert Error.graphlaw_class(err) == err.details.graphlaw_class
        assert err.class == :forbidden
      end
    end
  end

  describe "total translation of arbitrary terms" do
    test "non-refusal terms become catalogued errors and never raise" do
      for term <- [{:nif_error, :boom}, :weird_atom, "string failure", %{"ok" => false}, nil, 42] do
        err = Graphlaw.translate(term)
        assert %Error{} = err
        assert err.code in Error.codes()
        assert Error.graphlaw_class(err) in @classes
      end
    end

    test "GraphlawEx.Error terms pass through the same mapping" do
      wrapped = GraphlawEx.Error.wrap(GraphlawRefusal.new(:call_timeout))
      assert %Error{} = err = Graphlaw.translate(wrapped)
      assert err.code in Error.codes()
    end
  end

  describe "native AshR2RML errors derive the taxonomy class" do
    test "mapping from Splode class and bound codes" do
      assert Error.graphlaw_class(:REFUSED_QUERY_TIMEOUT) == :blocked_resource
      assert Error.graphlaw_class(:REFUSED_UNAUTHORIZED) == :refused_identity
      assert Error.graphlaw_class(:REFUSED_INVALID_INPUT) == :refused_structure
    end

    test "from_graphlaw/1 and from_graphlaw_term/1 agree with translate" do
      refusal = GraphlawRefusal.new(:call_timeout)
      assert Error.from_graphlaw(refusal).code == Graphlaw.translate(refusal).code
      assert Error.from_graphlaw_term(refusal).code == Graphlaw.translate(refusal).code
    end
  end
end
