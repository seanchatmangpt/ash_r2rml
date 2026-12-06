# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.W356DeltaBoundsTest do
  use ExUnit.Case, async: true

  alias AshR2RML.Delta

  @graph [{"urn:uuid:e-s", "urn:uuid:e-p", {:literal, "tiny"}}]

  # The quad shape Delta hands to NQuads (default-graph quads); mirrors Delta.quads/1.
  defp quads(graph), do: for({s, p, o} <- graph, do: {{:iri, s}, {:iri, p}, o, nil})

  # A byte bound that the Delta-stage check admits (graph size == bound, not exceeded) but the
  # NQuads-stage check refuses (the quad encoding is strictly larger than the triple encoding).
  # Only an `max_bytes` forwarded by `nquads_opts/1` can produce a refusal with subject :nquads.
  defp delta_passes_nquads_refuses_bound do
    bound = :erlang.external_size(@graph)
    assert :erlang.external_size(quads(@graph)) > bound
    bound
  end

  test "caller max_bytes is forwarded to the NQuads stage, which refuses (subject :nquads)" do
    bound = delta_passes_nquads_refuses_bound()

    assert {:error, %AshR2RML.Refusal{code: :REFUSED_RESOURCE_BOUND, subject: :nquads} = refusal} =
             Delta.root_digest(@graph, max_bytes: bound)

    assert refusal.evidence.max_bytes == bound
    assert refusal.evidence.bytes > bound
  end

  test "the Delta stage refuses first (subject :delta) when the bound is below the graph size" do
    assert {:error, %AshR2RML.Refusal{code: :REFUSED_RESOURCE_BOUND, subject: :delta}} =
             Delta.root_digest(@graph, max_bytes: 1)
  end

  test ":infinity without unsafe fails closed: the tiny graph is still bounded by the default" do
    # Falls to the 64 MiB default, which a tiny graph satisfies: no bound refusal at either stage.
    result = Delta.root_digest(@graph, max: :infinity, max_bytes: :infinity)

    refute match?({:error, %AshR2RML.Refusal{code: :REFUSED_RESOURCE_BOUND}}, result)
  end

  test "unsafe: true honours :infinity through both stages (no bound refusal)" do
    result = Delta.root_digest(@graph, max_bytes: :infinity, unsafe: true)

    refute match?({:error, %AshR2RML.Refusal{code: :REFUSED_RESOURCE_BOUND}}, result)
  end

  test "unsafe: true overrides the tight bound that otherwise refuses at :nquads" do
    bound = delta_passes_nquads_refuses_bound()

    result = Delta.root_digest(@graph, max_bytes: :infinity, unsafe: true)
    refute match?({:error, %AshR2RML.Refusal{subject: :nquads}}, result)

    assert {:error, %AshR2RML.Refusal{subject: :nquads}} =
             Delta.root_digest(@graph, max_bytes: bound)
  end
end
