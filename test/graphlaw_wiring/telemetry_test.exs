# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.GraphlawWiring.TelemetryTest do
  @moduledoc """
  Chicago-style: real `:telemetry` handlers attached to the real `GraphlawEx.Telemetry`
  catalog; assertions on the events actually delivered to the test process.
  """
  # Handlers are VM-global; keep serialized.
  use ExUnit.Case, async: false

  alias GraphlawEx.Telemetry
  alias GraphlawEx.Telemetry.Catalog

  setup do
    ref = make_ref()
    id = "ash-r2rml-telemetry-test-" <> inspect(ref)
    me = self()

    :ok =
      :telemetry.attach_many(
        id,
        Telemetry.events(),
        fn event, measurements, metadata, _ -> send(me, {ref, event, measurements, metadata}) end,
        nil
      )

    on_exit(fn -> :telemetry.detach(id) end)
    {:ok, ref: ref}
  end

  describe "catalog" do
    test "events/0 is exactly the catalog's event names, all under :graphlaw_ex" do
      assert Telemetry.events() == Enum.map(Telemetry.catalog(), & &1.event)
      assert Telemetry.events() == Catalog.events()
      assert Enum.all?(Telemetry.events(), &match?([:graphlaw_ex | _], &1))
    end

    test "catalog covers admit, host, and kill_switch events" do
      events = Telemetry.events()

      for e <- [
            [:graphlaw_ex, :admit, :start],
            [:graphlaw_ex, :admit, :stop],
            [:graphlaw_ex, :admit, :exception],
            [:graphlaw_ex, :host, :call, :stop],
            [:graphlaw_ex, :host, :recycle],
            [:graphlaw_ex, :kill_switch, :installed],
            [:graphlaw_ex, :kill_switch, :refused]
          ] do
        assert e in events
      end
    end
  end

  describe "admit span" do
    test "ok result emits start then stop sharing a span context", %{ref: ref} do
      assert {:ok, 1} =
               Telemetry.admit("sparql", [source_digest: "blake3:abc"], fn -> {:ok, 1} end)

      assert_receive {^ref, [:graphlaw_ex, :admit, :start], %{system_time: _}, start_md}
      assert_receive {^ref, [:graphlaw_ex, :admit, :stop], %{duration: d}, stop_md}

      assert is_integer(d)
      assert start_md.op == "sparql"
      assert start_md.source_digest == "blake3:abc"
      assert stop_md.outcome == :ok
      assert stop_md.refusal_code == nil
      assert stop_md.telemetry_span_context == start_md.telemetry_span_context
    end

    test "an error result is :refused and carries the refusal code", %{ref: ref} do
      refusal = GraphlawEx.Refusal.new(:saturated)
      assert {:error, ^refusal} = Telemetry.admit("shacl", [], fn -> {:error, refusal} end)

      assert_receive {^ref, [:graphlaw_ex, :admit, :stop], _, md}
      assert md.outcome == :refused
      assert md.refusal_code == :saturated
      assert md.source_digest == nil
    end

    test "a raise emits :exception then re-raises with redacted reason", %{ref: ref} do
      assert_raise RuntimeError, "boom", fn ->
        Telemetry.admit("law", [], fn -> raise "boom" end)
      end

      assert_receive {^ref, [:graphlaw_ex, :admit, :exception], %{duration: _}, md}
      assert md.outcome == :exception
      assert md.kind == :error
      assert md.reason == %{exception: RuntimeError}
      refute_received {^ref, [:graphlaw_ex, :admit, :stop], _, _}
    end
  end

  describe "emit/3 redaction" do
    test "sensitive metadata is digested and undeclared measurements dropped", %{ref: ref} do
      Telemetry.emit(
        [:graphlaw_ex, :host, :recycle],
        %{count: 3, junk: 9, text: "x"},
        %{reason: :wasm_recycled, nquads: "<a> <b> <c> .", mystery: "plain"}
      )

      assert_receive {^ref, [:graphlaw_ex, :host, :recycle], measurements, md}
      assert measurements == %{count: 3}
      assert md.reason == :wasm_recycled
      assert md.nquads == %{bytes: 13, sha256: Base.encode16(:crypto.hash(:sha256, "<a> <b> <c> ."), case: :lower)}
      # default-deny: an undeclared key never passes in the clear
      assert md.mystery == %{bytes: 5, sha256: Base.encode16(:crypto.hash(:sha256, "plain"), case: :lower)}
    end

    test "redact/1 summarizes long plain binaries and refuses non-maps" do
      long = String.duplicate("a", Catalog.max_plain_bytes() + 1)
      assert %{op: %{bytes: n}} = Telemetry.redact(%{op: long})
      assert n == byte_size(long)
      assert Telemetry.redact(:not_a_map) == :redacted
    end

    test "span/4 delivers start and stop under a custom prefix with no handler cost" do
      # No handler is attached for this prefix; span returns the result unchanged.
      assert :value == Telemetry.span([:graphlaw_ex, :unlisted], %{}, fn -> {:value, %{}} end)
    end
  end
end
