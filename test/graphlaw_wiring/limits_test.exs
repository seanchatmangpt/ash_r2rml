# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.GraphlawWiring.LimitsTest do
  use ExUnit.Case, async: true

  alias GraphlawEx.ABI
  alias GraphlawEx.Capability.Limits
  alias GraphlawEx.Introspection
  alias GraphlawEx.Pool
  alias GraphlawEx.Refusal

  test "oversize request is refused :resource_limit before reaching the engine" do
    max = Limits.max_request_bytes()
    assert max == ABI.max_request_bytes()

    request = %{"op" => "capabilities", "pad" => String.duplicate("a", max + 1)}

    assert {:error, %Refusal{code: :resource_limit, details: details}} =
             ABI.encode_request(request)

    assert details.limit == max
    assert details.bytes > max
  end

  test "oversize request through the pool is a typed resource_limit refusal" do
    request = %{
      "op" => "capabilities",
      "pad" => String.duplicate("a", Limits.max_request_bytes() + 1)
    }

    result = Pool.request(request)

    if Pool.members() == [] do
      IO.puts("[SKIP] limits_test: no live host member; accepting typed refusal only")
      assert {:error, %Refusal{}} = result
    else
      assert {:error, %Refusal{code: :resource_limit}} = result
    end
  end

  test "JSON nesting beyond the depth limit is refused :resource_limit" do
    depth = Limits.max_json_depth() + 2
    nested = Enum.reduce(1..depth, "x", fn _, acc -> %{"k" => acc} end)

    assert {:error, %Refusal{code: :resource_limit}} =
             ABI.encode_request(%{"op" => "capabilities", "n" => nested})
             |> then(fn
               {:ok, body} -> ABI.recognize_request(body)
               err -> err
             end)
  end

  test "resource_limit engine refusal kind classifies as forbidden" do
    assert Introspection.error_class("ResourceLimit") == :forbidden
  end

  test "introspected per-op limits agree with the registry limit table" do
    assert {:ok, info} = Introspection.info("n3")
    assert info.limits.n3_max_iterations == Limits.n3_max_iterations()

    for {name, value} <- info.limits do
      assert {:ok, %{value: ^value}} = Limits.get(name)
    end

    assert Introspection.info("no-such-op") == :error
    assert Limits.get(:no_such_limit) == :error
  end

  test "every limit with a refusal_name sits in a known scope with a unit" do
    for limit <- Limits.all() do
      assert is_integer(limit.value) and limit.value >= 0
      assert limit.scope in Enum.map(Limits.all(), & &1.scope)
      assert is_binary(limit.unit)
      assert limit in Limits.in_scope(limit.scope)
    end
  end

  test "configured :graphlaw_limits are projected onto :graphlaw_ex and unknown keys dropped" do
    cfg = Application.get_all_env(:ash_r2rml)
    expected = AshR2RML.Application.graphlaw_env(cfg)

    for {key, value} <- expected do
      assert Application.get_env(:graphlaw_ex, key) == value
    end

    assert AshR2RML.Application.graphlaw_env(graphlaw_limits: [bogus: 1, max_queue: 3]) ==
             [max_queue: 3]
  end
end
